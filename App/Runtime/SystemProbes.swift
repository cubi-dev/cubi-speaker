import Darwin
import os
import Foundation
import SpeakerCore
import SystemConfiguration

/// The system facts preflight and the settings defaults need. Everything blocks; callers that
/// care about the main thread hop off it first.
enum SystemProbes {
    static func computerName() -> String {
        if let name = SCDynamicStoreCopyComputerName(nil, nil) as String?, !name.isEmpty {
            return name
        }
        if let name = Host.current().localizedName, !name.isEmpty {
            return name
        }
        return "Mac"
    }

    /// The current key wins over the older misspelled one. Both live in the current user's
    /// preferences for the current host, which is where Control Center writes them.
    static func receiverOn() -> Bool {
        let app = "com.apple.controlcenter" as CFString
        let current = CFPreferencesCopyValue("AirplayReceiverEnabled" as CFString, app,
                                             kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        let legacy = CFPreferencesCopyValue("AirplayRecieverEnabled" as CFString, app,
                                            kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        return ReceiverStatus.isOn(currentKey: current as? Bool,
                                   legacyKey: legacy as? Bool,
                                   probe: { portIsOpen(7000) })
    }

    static func foreignShairportPIDs(excluding: Int32?) -> [Int32] {
        let byteCount = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard byteCount > 0 else { return [] }

        // Room for processes that started between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(byteCount) / MemoryLayout<pid_t>.size + 32)
        let actual = pids.withUnsafeMutableBytes { buffer in
            proc_listpids(UInt32(PROC_ALL_PIDS), 0, buffer.baseAddress,
                          Int32(buffer.count))
        }
        guard actual > 0 else { return [] }

        var nameBuffer = [CChar](repeating: 0, count: 256)   // PROC_PIDPATHINFO_MAXSIZE is not public
        var result: [Int32] = []
        let count = Int(actual) / MemoryLayout<pid_t>.size
        let ownProbes = probePIDs.withLock { $0 }
        for pid in pids.prefix(count) where pid > 0 && pid != excluding && !ownProbes.contains(pid) {
            let length = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            guard length > 0 else { continue }
            let name = nameBuffer.withUnsafeBufferPointer { bytes in
                String(decoding: bytes.prefix(Int(length)).prefix { $0 != 0 }.map {
                    UInt8(bitPattern: $0)
                }, as: UTF8.self)
            }
            if name == "shairport-sync" {
                result.append(pid)
            }
        }
        return result
    }

    static func shairportVersion(binary: String) async -> String? {
        await Task.detached(priority: .utility) {
            versionOutput(binary: binary)
        }.value
    }

    static func isExecutable(_ path: String) -> Bool {
        FileManager.default.isExecutableFile(atPath: path)
    }

    /// Pids of our own `-V` probes, which `foreignShairportPIDs` must not count as another
    /// instance when two preflights overlap.
    private static let probePIDs = OSAllocatedUnfairLock(initialState: Set<Int32>())

    /// One pipe for stdout and stderr, so neither can fill up while the other is read, and a
    /// 3 s limit, so a wrong binary override cannot hang preflight.
    private static func versionOutput(binary: String) -> String? {
        let process = Process()
        process.executableURL = URL(filePath: binary)
        process.arguments = ["-V"]
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output

        do {
            try process.run()
        } catch {
            return nil
        }
        let pid = process.processIdentifier
        probePIDs.withLock { _ = $0.insert(pid) }
        defer { probePIDs.withLock { _ = $0.remove(pid) } }
        // The parent's copy of the write end must close, or the read never sees end of file.
        try? output.fileHandleForWriting.close()

        // Every wait is bounded by one 3 s deadline, so a process the binary forked that keeps
        // the pipe open cannot hold the read past it either.
        let deadline = Date().addingTimeInterval(3)
        let descriptor = output.fileHandleForReading.fileDescriptor
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < 64 * 1024 {
            let remaining = Int32(deadline.timeIntervalSinceNow * 1000)
            guard remaining > 0 else { break }
            var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&waiting, 1, remaining)
            if ready < 0, errno == EINTR { continue }
            guard ready > 0 else { break }
            let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }   // end of file or an error
            data.append(contentsOf: buffer[0..<count])
        }
        if process.isRunning { kill(pid, SIGKILL) }
        process.waitUntilExit()
        guard process.terminationReason == .exit else { return nil }

        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// A non-blocking connect with a short poll. A refused or timed-out connection means off.
    private static func portIsOpen(_ port: UInt16) -> Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }

        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL, 0) | O_NONBLOCK)

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, "127.0.0.1", &address.sin_addr) == 1 else { return false }

        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                connect(descriptor, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var pollDescriptor = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
        let ready = poll(&pollDescriptor, 1, 300)
        guard ready > 0 else { return false }

        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &error, &length) == 0 else {
            return false
        }
        return error == 0
    }
}
