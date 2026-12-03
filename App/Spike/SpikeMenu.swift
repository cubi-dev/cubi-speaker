import Darwin
import os
import SpeakerCore
import SwiftUI

struct SpikeMenu: View {
    let speaker: SpikeSpeaker
    @Bindable var lock: LockSpike
    @State private var realSpeaker = RealSpeakerSpike()

    var body: some View {
        Text(speaker.status)
        Button("Start spike speaker") { speaker.start() }
            .disabled(speaker.isRunning)
        Button("Stop") { speaker.stop() }
            .disabled(!speaker.isRunning)

        Divider()

        Text(realSpeaker.status)
        Button("Start real speaker") { realSpeaker.start() }
            .disabled(realSpeaker.isRunning)
        Button("Stop real speaker") { realSpeaker.stop() }
            .disabled(!realSpeaker.isRunning)

        Divider()

        Picker("Lock screen variant", selection: $lock.variant) {
            ForEach(LockVariant.allCases) { variant in
                Text(variant.title).tag(variant)
            }
        }
        Text(lock.lastLock)
        Text(skyLightSummary)

        Divider()

        Button("Quit") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var skyLightSummary: String {
        let bridge = SkyLightBridge.shared
        return "SkyLight: lock screen \(bridge.canDelegateToLockScreen ? "yes" : "no"), full screen \(bridge.canDetectFullScreen ? "yes" : "no")"
    }
}

/// Task 13 spike: the real child, the app's config, and the metadata reader. Audio is not wired
/// yet, so its stdout descriptor is drained and closed on a background queue; the real
/// `AudioReader` arrives with AppModel.
@MainActor @Observable final class RealSpeakerSpike {
    private(set) var isRunning = false
    private(set) var status = "Real speaker off"

    @ObservationIgnored private let paths = AppPaths.live
    @ObservationIgnored private let logger = Logger(subsystem: "dev.cubi.speaker", category: "metadata")
    @ObservationIgnored private var process: ShairportProcess?
    @ObservationIgnored private var reader: MetadataPipeReader?

    func start() {
        guard !isRunning else { return }
        do {
            try paths.prepare()
            guard let binary = BinaryLocator.locate(override: nil, isExecutable: SystemProbes.isExecutable)
            else { throw RealSpeakerError.binaryMissing }

            let options = ShairportOptions(name: "cubi real", password: "", startingVolumeDB: -24,
                                           allowTakeover: false,
                                           pipePath: paths.metadataPipe.path, backend: .stdout)
            let config = ShairportConfigRenderer.render(options)

            let reader = MetadataPipeReader(path: paths.metadataPipe.path) { [logger] events in
                for event in events {
                    logger.notice("Metadata: \(Self.describe(event), privacy: .public)")
                }
            }
            try reader.start()

            let process = ShairportProcess(paths: paths)
            process.onExit = { [weak self] log in
                self?.childExited(log: log)
            }
            do {
                if let descriptor = try process.start(binary: binary, configText: config,
                                                      readsStdout: true) {
                    Self.drain(descriptor)
                }
            } catch {
                reader.cancel()
                throw error
            }

            self.reader = reader
            self.process = process
            isRunning = true
            status = "Real speaker running (pid \(process.pid ?? -1))"
        } catch {
            status = "Real speaker failed: \(error)"
        }
    }

    func stop() {
        guard let process else { return }
        status = "Stopping real speaker"
        Task {
            await process.stop()
        }
    }

    private func childExited(log: [String]) {
        process = nil
        reader?.cancel()
        reader = nil
        isRunning = false
        status = "Real speaker stopped"
        for line in log {
            logger.notice("stderr: \(line, privacy: .public)")
        }
    }

    /// Reads and discards stdout until end of file, then closes the descriptor.
    private static func drain(_ descriptor: Int32) {
        DispatchQueue(label: "dev.cubi.speaker.spike-stdout", qos: .utility).async {
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                let count = buffer.withUnsafeMutableBytes { bytes in
                    read(descriptor, bytes.baseAddress, bytes.count)
                }
                if count > 0 { continue }
                if count < 0, errno == EINTR { continue }
                break
            }
            close(descriptor)
        }
    }

    private static func describe(_ event: MetadataEvent) -> String {
        switch event {
        case .sessionBegan: "session began"
        case .sessionEnded: "session ended"
        case .paused: "paused"
        case .resumed: "resumed"
        case .trackBatchBegan: "track batch began"
        case .trackBatchEnded: "track batch ended"
        case .title(let text): "title \"\(text)\""
        case .artist(let text): "artist \"\(text)\""
        case .album(let text): "album \"\(text)\""
        case .deviceName(let name): "device \"\(name)\""
        case .senderID(let id): "sender \(id)"
        case .artwork(let data): "artwork \(data?.count ?? 0) bytes"
        case .progress(let progress): "progress \(progress.elapsed) / \(progress.duration)"
        case .volume(let volume): "volume \(volume.airplayDB) dB"
        }
    }
}

private enum RealSpeakerError: Error, CustomStringConvertible {
    case binaryMissing

    var description: String {
        switch self {
        case .binaryMissing: "shairport-sync not found"
        }
    }
}
