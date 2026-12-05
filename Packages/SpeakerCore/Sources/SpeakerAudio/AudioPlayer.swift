import AVFoundation
import CoreAudio
import Foundation
import SpeakerCore

/// Plays PCM from an `AudioRingBuffer` through one `AVAudioEngine` onto a chosen output device
/// (or the Mac's current default output).
@MainActor public final class AudioPlayer {
    public private(set) var isRunning = false
    /// The device the HAL output unit is bound to right now, read back from the unit. It can
    /// differ from what `setOutput` asked for when binding failed.
    public var outputDeviceID: AudioDeviceID? { currentOutputDeviceID() }

    private let ring: AudioRingBuffer
    private let sourceFormat: AVAudioFormat
    private let sourceNode: AVAudioSourceNode
    private let engine: AVAudioEngine
    /// The same engine, for the nonisolated deinit. The macOS 26 SDK does not mark
    /// `AVAudioEngine` as Sendable, so reading `engine` there fails to compile; deinit runs
    /// only after every other reference is gone, so the unchecked wrapper is safe.
    private let engineForDeinit: EngineHandle
    private struct EngineHandle: @unchecked Sendable { let engine: AVAudioEngine }
    // Set once in init on @MainActor and removed in deinit after all references are gone.
    nonisolated(unsafe) private var configObserver: NSObjectProtocol?

    private var pinnedDevice: AudioDeviceID?
    private var wantsRunning = false

    /// Keeps `AudioPlayer` out of AVFAudio's notification queue: the notification block only
    /// retains/releases the box, and `value` is never loaded or released off `@MainActor`.
    @MainActor private final class WeakBox {
        weak var value: AudioPlayer?
        init(_ value: AudioPlayer) { self.value = value }
    }

    public init(ring: AudioRingBuffer) {
        self.ring = ring
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: PCMFormat.sampleRate,
            channels: AVAudioChannelCount(PCMFormat.channels),
            interleaved: false
        ) else {
            fatalError("Failed to create 44.1 kHz stereo Float32 AVAudioFormat")
        }
        self.sourceFormat = format
        let engine = AVAudioEngine()
        let node = Self.makeSourceNode(ring: ring, format: format)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, fromBus: 0, toBus: 0, format: format)
        // Touch outputNode so its AUHAL unit exists before the first setOutput/start.
        _ = engine.outputNode
        self.engine = engine
        self.engineForDeinit = EngineHandle(engine: engine)
        self.sourceNode = node
        let box = WeakBox(self)
        self.configObserver = Self.makeConfigurationChangeObserver(engine: engine, box: box)
    }

    deinit {
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        engineForDeinit.engine.stop()
    }

    /// Picks the output device. Pass `nil` to follow the Mac's current default output (which is
    /// still set explicitly on the HAL output unit). Switching while running keeps the ring.
    public func setOutput(_ device: AudioDeviceID?) {
        pinnedDevice = device
        reconfigureForCurrentTarget()
    }

    /// Starts playback onto the configured output. No-op while already running.
    public func start() {
        wantsRunning = true
        if isRunning && engine.isRunning { return }
        startEngineOnTargetDevice()
    }

    /// Stops playback and discards buffered audio without touching the producer's write position.
    public func stop() {
        wantsRunning = false
        engine.stop()
        isRunning = false
        ring.discardBuffered()
    }

    /// When following the Mac's default output, moves playback to the new default while keeping
    /// the ring buffer intact.
    public func defaultOutputChanged() {
        guard pinnedDevice == nil else { return }
        reconfigureForCurrentTarget()
    }

    // MARK: Private

    private func resolvedTargetDeviceID() -> AudioDeviceID? {
        pinnedDevice ?? OutputDevices.defaultOutputDeviceID()
    }

    private func reconfigureForCurrentTarget() {
        guard let targetID = resolvedTargetDeviceID() else {
            if wantsRunning {
                engine.stop()
                isRunning = false
            }
            return
        }

        if wantsRunning {
            if isRunning && engine.isRunning && currentOutputDeviceID() == targetID {
                return
            }
            engine.stop()
            isRunning = false
            startEngine(on: targetID)
        } else {
            _ = applyOutputDevice(targetID)
        }
    }

    private func startEngineOnTargetDevice() {
        guard let targetID = resolvedTargetDeviceID() else {
            NSLog("AudioPlayer: no output device available")
            isRunning = false
            return
        }
        startEngine(on: targetID)
    }

    private func startEngine(on targetID: AudioDeviceID) {
        guard applyOutputDevice(targetID), reconnectGraph() else {
            isRunning = false
            return
        }
        engine.prepare()
        do {
            try engine.start()
            isRunning = engine.isRunning
        } catch {
            NSLog("AudioPlayer: engine.start failed on device %u: %@", targetID, error.localizedDescription)
            isRunning = false
        }
    }

    private func reconnectGraph() -> Bool {
        let outputFormat = engine.outputNode.outputFormat(forBus: 0)
        guard outputFormat.channelCount > 0 && outputFormat.sampleRate > 0 else {
            NSLog("AudioPlayer: outputNode has invalid format (%u ch, %.0f Hz)",
                  outputFormat.channelCount, outputFormat.sampleRate)
            return false
        }
        engine.connect(sourceNode, to: engine.mainMixerNode, fromBus: 0, toBus: 0, format: sourceFormat)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        return true
    }

    private func currentOutputDeviceID() -> AudioDeviceID? {
        guard let unit = engine.outputNode.audioUnit else { return nil }
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioUnitGetProperty(
            unit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &id,
            &size
        )
        guard status == noErr, id != kAudioObjectUnknown else { return nil }
        return id
    }

    private func applyOutputDevice(_ targetID: AudioDeviceID) -> Bool {
        guard let unit = engine.outputNode.audioUnit else {
            NSLog("AudioPlayer: outputNode has no audioUnit")
            return false
        }
        if currentOutputDeviceID() == targetID { return true }
        var id = targetID
        let status = AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &id,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        if status != noErr {
            NSLog("AudioPlayer: set CurrentDevice %u failed: %d", targetID, status)
            return false
        }
        return true
    }

    private func handleConfigurationChange() {
        guard wantsRunning else {
            isRunning = false
            return
        }
        guard let targetID = resolvedTargetDeviceID() else {
            engine.stop()
            isRunning = false
            return
        }
        if isRunning && engine.isRunning && currentOutputDeviceID() == targetID {
            return
        }
        engine.stop()
        isRunning = false
        startEngine(on: targetID)
    }

    /// Built outside `@MainActor` so the render closure does not inherit main-actor isolation
    /// and never runs an executor check on the real-time audio thread. Indexes `AudioBufferList`
    /// directly via C layout offsets so resilient CoreAudio overlay metadata is never touched on
    /// the audio thread.
    private nonisolated static func makeSourceNode(
        ring: AudioRingBuffer,
        format: AVAudioFormat
    ) -> AVAudioSourceNode {
        let buffersOffset = MemoryLayout<AudioBufferList>.offset(of: \.mBuffers) ?? 8
        return AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            guard audioBufferList.pointee.mNumberBuffers >= 2 else { return noErr }
            let buffers = UnsafeRawPointer(audioBufferList)
                .advanced(by: buffersOffset)
                .assumingMemoryBound(to: AudioBuffer.self)
            let b0 = buffers[0]
            let b1 = buffers[1]
            guard let left = b0.mData?.assumingMemoryBound(to: Float.self),
                  let right = b1.mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            let maxLeft = Int(b0.mDataByteSize) / 4
            let maxRight = Int(b1.mDataByteSize) / 4
            let maxCap = maxLeft < maxRight ? maxLeft : maxRight
            let requested = Int(frameCount)
            let frames = requested < maxCap ? requested : maxCap
            ring.render(left: left, right: right, frames: frames)
            return noErr
        }
    }

    /// `AVAudioEngineConfigurationChange` arrives on an AVFAudio queue. Capturing only `box`
    /// ensures `AudioPlayer` (and `engine`) is never loaded or released on AVFAudio's queue.
    private nonisolated static func makeConfigurationChangeObserver(
        engine: AVAudioEngine,
        box: WeakBox
    ) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { _ in
            Task { @MainActor in
                box.value?.handleConfigurationChange()
            }
        }
    }
}
