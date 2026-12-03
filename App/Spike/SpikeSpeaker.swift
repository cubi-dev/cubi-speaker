import AppKit
import Observation
import SpeakerAudio
import SpeakerCore

/// Runs Shairport Sync as "cubi spike" and plays its stdout, to test the packaged app path:
/// the Local Network prompt, spawning the child, and audio through `AudioReader` and `AudioPlayer`.
@MainActor @Observable final class SpikeSpeaker {
    private(set) var isRunning = false
    private(set) var status = "Idle"

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var reader: AudioReader?
    @ObservationIgnored private var player: AudioPlayer?
    @ObservationIgnored private var devices: OutputDevices?
    @ObservationIgnored private var killTask: Task<Void, Never>?

    /// Same keys as `spikes/run-spike.sh`, with metadata off.
    private static let config = """
        general = {
          name = "cubi spike";
          port = 5100;
          udp_port_base = 6101;
          output_backend = "stdout";
          audio_backend_buffer_desired_length_in_seconds = 0.1;
        };
        stdout = {
          output_rate = 44100;
          output_format = "S16_LE";
          output_channels = 2;
        };
        metadata = {
          enabled = "no";
        };

        """

    private static let binaryCandidates = ["/opt/homebrew/bin/shairport-sync", "/usr/local/bin/shairport-sync"]

    func start() {
        guard process == nil else { return }
        do {
            try launch()
        } catch {
            status = "Failed: \(error)"
        }
    }

    /// SIGTERM now, SIGKILL after 2 s if the child is still alive. A second call while stopping
    /// does nothing, so it cannot push the SIGKILL back.
    func stop() {
        guard let process, process.isRunning, killTask == nil else { return }
        status = "Stopping"
        let pid = process.processIdentifier
        process.terminate()
        killTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, let current = self.process,
                  current.processIdentifier == pid, current.isRunning
            else { return }
            kill(pid, SIGKILL)
        }
    }

    /// Called on quit: blocks for at most 2 s so the child never outlives the app.
    func terminateNow() {
        guard let process, process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(2)
        while process.isRunning, Date() < deadline {
            usleep(20_000)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
    }

    private func launch() throws {
        let directory = try Self.supportDirectory()
        let confURL = directory.appending(path: "spike.conf")
        try Self.config.write(to: confURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: confURL.path)

        guard let binary = Self.binaryCandidates.first(where: FileManager.default.isExecutableFile(atPath:))
        else { throw SpikeError.shairportMissing }

        let logURL = directory.appending(path: "spike-stderr.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)   // truncates
        let log = try FileHandle(forWritingTo: logURL)
        defer { try? log.close() }

        // A raw pipe: AudioReader takes ownership of the read end and closes it itself.
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else { throw SpikeError.pipe(errno) }
        let readEnd = ends[0]
        _ = fcntl(readEnd, F_SETFD, FD_CLOEXEC)
        let writeEnd = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)

        let process = Process()
        process.executableURL = URL(filePath: binary)
        process.arguments = ["-c", confURL.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = writeEnd
        process.standardError = log
        process.terminationHandler = { [weak self] finished in
            let pid = finished.processIdentifier
            let code = finished.terminationStatus
            Task { @MainActor in self?.childExited(pid: pid, code: code) }
        }
        do {
            try process.run()
        } catch {
            close(readEnd)
            try? writeEnd.close()
            throw error
        }
        // The child holds its own copy; the app must drop its copy so EOF arrives on exit.
        try? writeEnd.close()

        let ring = AudioRingBuffer()
        let player = AudioPlayer(ring: ring)
        player.setOutput(nil)
        let devices = OutputDevices()
        devices.onChange = { [weak player] in player?.defaultOutputChanged() }

        // Each callback checks that its reader is still the current one: `childExited` cancels the
        // reader in a later task, so a callback already queued on the main queue can still run.
        let reader = AudioReader(fileDescriptor: readEnd, ring: ring)
        reader.onInputStarted = { [weak self, weak reader] in
            guard let self, let reader, self.reader === reader else { return }
            self.player?.start()
            self.status = "Playing"
        }
        reader.onInputStopped = { [weak self, weak reader] in
            guard let self, let reader, self.reader === reader else { return }
            self.player?.stop()
            self.status = "Running, no audio"
        }
        reader.onEndOfFile = { [weak self, weak reader] in
            guard let self, let reader, self.reader === reader else { return }
            self.status = "shairport-sync closed its output"
        }
        reader.start()

        self.process = process
        self.player = player
        self.devices = devices
        self.reader = reader
        isRunning = true
        status = "Running as \"cubi spike\" on port 5100"
    }

    private func childExited(pid: Int32, code: Int32) {
        guard let process, process.processIdentifier == pid else { return }
        self.process = nil
        killTask?.cancel()
        killTask = nil
        player?.stop()
        player = nil
        devices = nil
        if let reader {
            self.reader = nil
            Task { await reader.cancel() }
        }
        isRunning = false
        status = "Stopped (exit status \(code))"
    }

    private static func supportDirectory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let directory = base.appending(path: "cubi-speaker", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

enum SpikeError: Error, CustomStringConvertible {
    case shairportMissing
    case pipe(Int32)

    var description: String {
        switch self {
        case .shairportMissing: "shairport-sync not found in /opt/homebrew/bin or /usr/local/bin"
        case .pipe(let code): "pipe() failed: \(String(cString: strerror(code)))"
        }
    }
}
