import Darwin
import Dispatch
import Foundation
import SpeakerAudio
import SpeakerCore

/// Command-line driver for the Task 3 audio spike.
///
/// Reads raw 44 100 Hz S16_LE stereo PCM from stdin (piped from `shairport-sync` with the `stdout`
/// backend), plays it via `AudioPlayer`, and prints one status line per second to stderr:
///   `fill=<ms>ms underruns=<n> boundary=<n> dropped=<frames> level=<0.00> device="<name>"
///    engine_device="<name>" engine=<running|stopped>`
/// `underruns` counts only underruns inside a stream; `boundary` counts the ones at stream edges
/// (final drain on pause, silence lead-in on resume), see `UnderrunTally`. `dropped` counts frames
/// lost because the ring was full; the stdout backend's lead-in burst adds up to about 1 s of
/// silence there at each stream start. `device` is the device asked for; `engine_device` is the
/// device the HAL output unit is bound to.
///
/// Options:
///   --device <UID>   Pin playback to a specific CoreAudio device UID instead of following default.
///   --list-devices   Print available output devices to stdout and exit.
@MainActor final class SpikeRunner {
    private let pinnedUID: String?
    private let ring = AudioRingBuffer()
    private let devices = OutputDevices()
    private let player: AudioPlayer
    private let reader: AudioReader

    private var pollTimer: DispatchSourceTimer?
    private var signalSources: [DispatchSourceSignal] = []
    private var ticks = 0
    private var tally = UnderrunTally()
    private var finished = false

    init(pinnedUID: String?) {
        self.pinnedUID = pinnedUID
        self.player = AudioPlayer(ring: ring)
        self.reader = AudioReader(fileDescriptor: STDIN_FILENO, ring: ring)
    }

    func run() -> Never {
        installSignalHandlers()
        syncOutputSelection(initial: true)

        devices.onChange = { [weak self] in
            self?.syncOutputSelection(initial: false)
        }

        reader.onInputStarted = { [weak self] in
            guard let self, !self.finished else { return }
            self.player.start()
        }
        reader.onInputStopped = { [weak self] in
            guard let self, !self.finished else { return }
            self.tally.inputStopped()
            self.player.stop()
        }
        reader.onEndOfFile = { [weak self] in
            self?.shutdown(reason: "eof")
        }

        startStatusTimer()
        reader.start()
        // Keep the real main thread alive (unlike dispatchMain(), which exits the main pthread
        // and runs DispatchQueue.main blocks on worker threads where MainActor.assumeIsolated traps).
        RunLoop.main.add(Port(), forMode: .default)
        RunLoop.main.run()
        exit(0)
    }

    private func syncOutputSelection(initial: Bool) {
        if let pinnedUID {
            if let dev = devices.all.first(where: { $0.uid == pinnedUID }) {
                player.setOutput(dev.id)
            } else {
                if initial {
                    writeStderr("AudioSpike: device UID \"\(pinnedUID)\" not connected; falling back to default output\n")
                }
                player.setOutput(nil)
            }
        } else if initial {
            player.setOutput(nil)
        } else {
            player.defaultOutputChanged()
        }
    }

    private func currentDeviceLabel() -> String {
        if let pinnedUID {
            if let dev = devices.all.first(where: { $0.uid == pinnedUID }) {
                return dev.name
            }
            let fallback = devices.defaultDevice?.name ?? "none"
            return "\(fallback) (fallback; \(pinnedUID) missing)"
        }
        return devices.defaultDevice?.name ?? "none"
    }

    private func startStatusTimer() {
        // Sample level every 20 ms so we detect the first non-silent block promptly after the
        // lead-in silence burst, and print one status line every 50 ticks (1.0 s).
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        pollTimer = timer
        timer.resume()
    }

    private func tick() {
        let level = sampleRing()

        ticks += 1
        guard ticks % 50 == 0 else { return }
        printStatus(level: level)
    }

    /// Feeds the tally and returns the level. Order matters (see `UnderrunTally.observe`): the
    /// underrun count first, then `isPrimed`, then `level`.
    private func sampleRing() -> Float {
        let total = ring.underrunCount
        let primed = ring.isPrimed
        let level = ring.level
        tally.observe(totalUnderruns: total, isPrimed: primed, level: level)
        return level
    }

    private func engineDeviceLabel() -> String {
        guard let id = player.outputDeviceID else { return "none" }
        return devices.all.first(where: { $0.id == id })?.name ?? "id \(id)"
    }

    private func printStatus(level: Float) {
        let fillMs = Int((Double(ring.fillFrames) / PCMFormat.sampleRate * 1000.0).rounded())
        let levelText = String(format: "%.2f", Double(level))
        let deviceName = currentDeviceLabel().replacingOccurrences(of: "\"", with: "\\\"")
        let engineDevice = engineDeviceLabel().replacingOccurrences(of: "\"", with: "\\\"")
        let engineState = player.isRunning ? "running" : "stopped"
        writeStderr("fill=\(fillMs)ms underruns=\(tally.streamUnderruns) boundary=\(tally.boundaryUnderruns) "
            + "dropped=\(ring.droppedFrames) level=\(levelText) device=\"\(deviceName)\" "
            + "engine_device=\"\(engineDevice)\" engine=\(engineState)\n")
    }

    private func installSignalHandlers() {
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.shutdown(reason: "signal \(sig)")
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func shutdown(reason: String) {
        guard !finished else { return }
        finished = true
        pollTimer?.cancel()
        pollTimer = nil
        for source in signalSources { source.cancel() }
        signalSources.removeAll()
        // Print before stop(): stop() discards the ring, which would always show fill=0.
        printStatus(level: sampleRing())
        player.stop()
        writeStderr("AudioSpike: exiting (\(reason))\n")
        Task { @MainActor in
            await reader.cancel()
            exit(0)
        }
    }
}

private func writeStdout(_ text: String) {
    if let data = text.data(using: .utf8) {
        try? FileHandle.standardOutput.write(contentsOf: data)
    }
}

private func writeStderr(_ text: String) {
    if let data = text.data(using: .utf8) {
        try? FileHandle.standardError.write(contentsOf: data)
    }
}

// MARK: - CLI parsing

var pinnedUID: String?
var listDevicesOnly = false
let args = Array(CommandLine.arguments.dropFirst())
var index = 0
while index < args.count {
    switch args[index] {
    case "--device":
        guard index + 1 < args.count else {
            writeStderr("Usage: AudioSpike [--device <UID>] [--list-devices]\n")
            exit(2)
        }
        pinnedUID = args[index + 1]
        index += 2
    case "--list-devices":
        listDevicesOnly = true
        index += 1
    case "-h", "--help":
        writeStderr("Usage: AudioSpike [--device <UID>] [--list-devices]\n")
        exit(0)
    default:
        writeStderr("Unknown option: \(args[index])\nUsage: AudioSpike [--device <UID>] [--list-devices]\n")
        exit(2)
    }
}

MainActor.assumeIsolated {
    if listDevicesOnly {
        let devices = OutputDevices()
        let defaultID = devices.defaultDevice?.id
        for dev in devices.all {
            let mark = dev.id == defaultID ? "*" : " "
            let kind = dev.isBuiltIn ? "built-in" : "external"
            writeStdout("\(mark) [\(dev.id)] \(dev.name) | uid=\(dev.uid) | \(kind)\n")
        }
        exit(0)
    }

    let runner = SpikeRunner(pinnedUID: pinnedUID)
    runner.run()
}
