import Foundation
import os
import SpeakerAudio
import SpeakerCore

/// Owns the audio reader for one child stream at a time and keeps the player on the resolved
/// output device. A detach is serialized so a new attach never has its ring reset undone by the
/// previous stream's drain.
@MainActor final class AudioOutputController {
    private let devices: OutputDevices
    private let player: AudioPlayer
    private let ring: AudioRingBuffer
    private let logger = Logger(subsystem: "dev.cubi.speaker", category: "audio")

    private var reader: AudioReader?
    private var detachTask: Task<Void, Never>?
    private var attachTask: Task<Void, Never>?
    /// Mirrors the current reader's input state from its callbacks.
    private var inputActive = false
    /// Bumped by every attach and detach. An attach still waiting when the number moves on
    /// belongs to a stream that already ended, so it closes its descriptor instead of reading.
    private var generation = 0

    init(devices: OutputDevices, player: AudioPlayer, ring: AudioRingBuffer) {
        self.devices = devices
        self.player = player
        self.ring = ring
    }

    /// Takes ownership of `stdoutFD`. Waits for any pending detach first, so the old stream's
    /// 300 ms drain cannot stop the new one.
    func attach(stdoutFD: Int32) async {
        beginAttach(stdoutFD: stdoutFD)
        await attachTask?.value
    }

    /// Claims the stream synchronously, so a child exit that lands before the attach runs
    /// (`beginDetach`) cancels it instead of finding nothing to detach.
    func beginAttach(stdoutFD: Int32) {
        generation += 1
        let claimed = generation
        let previousAttach = attachTask
        attachTask = Task { @MainActor [weak self] in
            await previousAttach?.value
            guard let self else { close(stdoutFD); return }
            await self.attachNow(stdoutFD: stdoutFD, claimed: claimed)
        }
    }

    private func attachNow(stdoutFD: Int32, claimed: Int) async {
        if let detachTask {
            await detachTask.value
        }
        if let previous = reader {
            self.reader = nil
            await previous.cancel()
        }
        guard generation == claimed else {
            close(stdoutFD)
            logger.debug("dropped the stdout of a child that already exited")
            return
        }
        player.stop()
        ring.reset()
        logger.debug("ring reset for a new stdout stream")

        let reader = AudioReader(fileDescriptor: stdoutFD, ring: ring)
        inputActive = false
        reader.onInputStarted = { [weak self, weak reader] in
            guard let self, let reader, self.reader === reader else { return }
            self.inputActive = true
            self.player.start()
        }
        reader.onInputStopped = { [weak self, weak reader] in
            guard let self, let reader, self.reader === reader else { return }
            self.inputActive = false
            self.player.stop()
        }
        // EOF also reaches `ShairportProcess.onExit`, which runs the full reset and detach.
        reader.onEndOfFile = {}
        self.reader = reader
        reader.start()
    }

    /// Cancels the reader, lets up to 300 ms of buffered audio finish, then stops the player.
    func detach() async {
        beginDetach()
        if let detachTask {
            await detachTask.value
        }
    }

    /// Takes the current reader synchronously, so a later `attach` always sees the pending
    /// detach and a late drain can never cancel the next child's reader.
    func beginDetach() {
        generation += 1
        guard detachTask == nil else { return }
        guard let reader else {
            player.stop()
            return
        }
        self.reader = nil
        inputActive = false
        detachTask = Task { @MainActor [weak self] in
            await reader.cancel()
            try? await Task.sleep(for: .milliseconds(300))
            self?.player.stop()
            self?.detachTask = nil
        }
    }

    /// Resolves the saved output and applies it to the player. Every transition calls
    /// `setOutput`: follow and a missing device use the default, a fixed one is pinned by id.
    func apply(saved: OutputDeviceRef?) -> OutputResolution {
        let resolution = OutputResolver.resolve(
            saved: saved,
            devices: summaries,
            defaultUID: devices.defaultDevice?.uid
        )
        switch resolution {
        case .follow, .missing:
            player.setOutput(nil)
        case .fixed(let device):
            player.setOutput(devices.all.first { $0.uid == device.uid }?.id)
        }
        return resolution
    }

    func stopPlayback() {
        player.stop()
    }

    /// A pause on iOS sends `pend`, and a resume within 3 s sends `pbeg` while the reader still
    /// counts its input as active, so `onInputStarted` will not fire again. Restart here; if no
    /// new audio follows, the quiet timer stops the player again.
    func resumePlaybackIfInputActive() {
        guard reader != nil, inputActive else { return }
        player.start()
        logger.debug("player restarted at session start, input still active")
    }

    var summaries: [DeviceSummary] {
        devices.all.map {
            DeviceSummary(uid: $0.uid, name: $0.name, isBuiltIn: $0.isBuiltIn)
        }
    }
}
