import Darwin
import Foundation
import os

enum ShairportProcessError: Error, CustomStringConvertible {
    case alreadyRunning
    case pipeFailed(Int32)

    var description: String {
        switch self {
        case .alreadyRunning: "shairport-sync is already running"
        case .pipeFailed(let code): "pipe() failed: \(String(cString: strerror(code)))"
        }
    }
}

/// One `shairport-sync` child. Starting and stopping happen on the main actor; the stderr
/// reader and the termination handler are the only work that runs elsewhere.
@MainActor final class ShairportProcess {
    /// The stderr lines still worth showing, plus the line the pipe has not finished.
    private struct StderrTail: Sendable {
        var lines: [String] = []
        var partial = ""
    }

    private let paths: AppPaths
    private var process: Process?
    private var stderrPipe: Pipe?
    private var exitWaiters: [CheckedContinuation<Void, Never>] = []

    /// Called on the main actor after the child exits, with the last 20 stderr lines.
    var onExit: ((_ log: [String]) -> Void)?
    var pid: Int32? { process?.processIdentifier }

    init(paths: AppPaths) {
        self.paths = paths
    }

    /// Writes the config with mode 0600, starts the child, and records its pid. The returned
    /// descriptor is the stdout read end, owned by the caller, or nil when `readsStdout` is false.
    func start(binary: String, configText: String, readsStdout: Bool) throws -> Int32? {
        guard process == nil else { throw ShairportProcessError.alreadyRunning }

        try writeConfig(configText)

        let stderrPipe = Pipe()
        let tail = OSAllocatedUnfairLock(initialState: StderrTail())
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                tail.withLock { state in
                    guard !state.partial.isEmpty else { return }
                    Self.appendLine(state.partial, to: &state)
                    state.partial = ""
                }
                return
            }
            tail.withLock { state in
                Self.append(String(decoding: data, as: UTF8.self), to: &state)
            }
        }

        // A raw pipe, not `Pipe`: the caller gets the read end and closes it itself, and no
        // FileHandle can later close a descriptor number that a restart has reused.
        var readEnd: Int32?
        var writeEnd: FileHandle?
        if readsStdout {
            var descriptors: [Int32] = [-1, -1]
            guard pipe(&descriptors) == 0 else {
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                throw ShairportProcessError.pipeFailed(errno)
            }
            readEnd = descriptors[0]
            _ = fcntl(descriptors[0], F_SETFD, FD_CLOEXEC)
            writeEnd = FileHandle(fileDescriptor: descriptors[1], closeOnDealloc: true)
        }

        let child = Process()
        child.executableURL = URL(filePath: binary)
        child.arguments = ["-c", paths.config.path]
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = writeEnd ?? FileHandle.nullDevice
        child.standardError = stderrPipe
        let stderrReader = stderrPipe.fileHandleForReading
        child.terminationHandler = { [weak self] finished in
            let pid = finished.processIdentifier
            // The exit can be reported before the readability handler has seen the last
            // stderr bytes, which hold the fatal error. Take what is already in the pipe
            // without blocking: a process the child forked may still hold the write end, so
            // waiting for end of file could hang `stop()` forever.
            stderrReader.readabilityHandler = nil
            let rest = Self.readAvailableNow(stderrReader.fileDescriptor)
            let log = tail.withLock { state in
                if !rest.isEmpty { Self.append(String(decoding: rest, as: UTF8.self), to: &state) }
                if !state.partial.isEmpty {
                    Self.appendLine(state.partial, to: &state)
                    state.partial = ""
                }
                return state.lines
            }
            Task { @MainActor in
                self?.childExited(pid: pid, log: log)
            }
        }

        do {
            try child.run()
        } catch {
            if let readEnd { close(readEnd) }
            try? writeEnd?.close()
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            throw error
        }
        // The child holds its own copies; the parent must drop them so stdout and stderr
        // report EOF when it exits.
        try? writeEnd?.close()
        try? stderrPipe.fileHandleForWriting.close()

        do {
            try writePidFile(child.processIdentifier)
        } catch {
            // No pid file means a later launch cannot find this child, and `process` is never
            // set, so `stop()` cannot reach it. It has only just started, so SIGKILL it: unlike
            // SIGTERM it cannot be caught or ignored. The signal lands asynchronously, so wait
            // until `Process` has reaped it (about 1 ms on a MacBook Pro; the child's ports are
            // free after about 0.3 ms) and port 7000 is free when the machine retries. The 50 ms
            // cap bounds the main-actor stall on this rare path; `start()` stays synchronous
            // because the machine relies on hearing its result before any other event.
            kill(child.processIdentifier, SIGKILL)
            let deadline = Date().addingTimeInterval(0.05)
            while child.isRunning, Date() < deadline { usleep(200) }
            if let readEnd { close(readEnd) }
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            try? FileManager.default.removeItem(at: paths.pidFile)
            throw error
        }

        self.process = child
        self.stderrPipe = stderrPipe
        return readEnd
    }

    /// SIGTERM, then SIGKILL after 2 s. Returns once the child has exited.
    func stop() async {
        guard let child = process, child.isRunning else { return }
        await withCheckedContinuation { continuation in
            exitWaiters.append(continuation)
            child.terminate()
            Task { @MainActor [weak self, weak child] in
                try? await Task.sleep(for: .seconds(2))
                guard let self, let child, self.process === child, child.isRunning else { return }
                kill(child.processIdentifier, SIGKILL)
            }
        }
    }

    /// Stops a child that outlived the app. The pid file alone is not trusted: the process
    /// arguments must still contain our config path, so a recycled pid is never signalled.
    nonisolated static func cleanUpOrphan(paths: AppPaths) {
        guard let data = try? Data(contentsOf: paths.pidFile),
              let text = String(data: data, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 0,
              isAlive(pid)
        else {
            try? FileManager.default.removeItem(at: paths.pidFile)
            return
        }
        // A live pid whose arguments cannot be read keeps the pid file, so a later launch can
        // try again instead of losing track of a possible orphan.
        guard let args = arguments(of: pid) else { return }
        defer { try? FileManager.default.removeItem(at: paths.pidFile) }
        guard args.contains(paths.config.path) else { return }

        _ = kill(pid, SIGTERM)
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, isAlive(pid) {
            usleep(20_000)
        }
        if isAlive(pid), let args = arguments(of: pid), args.contains(paths.config.path) {
            _ = kill(pid, SIGKILL)
        }
    }

    private func childExited(pid: Int32, log: [String]) {
        guard let child = process, child.processIdentifier == pid else { return }
        process = nil
        stderrPipe?.fileHandleForReading.readabilityHandler = nil
        stderrPipe = nil
        try? FileManager.default.removeItem(at: paths.pidFile)
        let waiters = exitWaiters
        exitWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
        onExit?(log)
    }

    private func writeConfig(_ text: String) throws {
        try text.write(to: paths.config, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600],
                                              ofItemAtPath: paths.config.path)
    }

    private func writePidFile(_ pid: Int32) throws {
        try "\(pid)\n".write(to: paths.pidFile, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                               ofItemAtPath: paths.pidFile.path)
    }

    nonisolated private static func append(_ text: String, to state: inout StderrTail) {
        state.partial.append(contentsOf: text)
        while let newline = state.partial.firstIndex(of: "\n") {
            Self.appendLine(String(state.partial[..<newline]), to: &state)
            state.partial.removeSubrange(state.partial.startIndex...newline)
        }
    }

    nonisolated private static func appendLine(_ line: String, to state: inout StderrTail) {
        state.lines.append(line)
        if state.lines.count > 20 {
            state.lines.removeFirst(state.lines.count - 20)
        }
    }

    /// Reads whatever the pipe holds right now and stops at the first empty or would-block read.
    nonisolated private static func readAvailableNow(_ descriptor: Int32) -> Data {
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else { return Data() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while result.count < 64 * 1024 {
            let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
            guard count > 0 else { break }
            result.append(contentsOf: buffer[0..<count])
        }
        return result
    }

    nonisolated private static func isAlive(_ pid: Int32) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    /// `KERN_PROCARGS2` is an `argc` followed by the executable path, NUL padding, and the
    /// NUL-terminated arguments.
    nonisolated private static func arguments(of pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        let nameCount = UInt32(mib.count)
        guard sysctl(&mib, nameCount, nil, &size, nil, 0) == 0,
              size > MemoryLayout<Int32>.size
        else { return nil }

        var buffer = [UInt8](repeating: 0, count: size)
        let result = buffer.withUnsafeMutableBytes { bytes in
            sysctl(&mib, nameCount, bytes.baseAddress, &size, nil, 0)
        }
        guard result == 0 else { return nil }

        let argumentCount = buffer.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: 0, as: Int32.self)
        }
        guard argumentCount >= 0 else { return nil }

        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }   // executable path
        while index < size, buffer[index] == 0 { index += 1 }   // alignment padding

        var arguments: [String] = []
        var current: [UInt8] = []
        while index < size, arguments.count < Int(argumentCount) {
            if buffer[index] == 0 {
                arguments.append(String(decoding: current, as: UTF8.self))
                current.removeAll(keepingCapacity: true)
            } else {
                current.append(buffer[index])
            }
            index += 1
        }
        return arguments
    }
}
