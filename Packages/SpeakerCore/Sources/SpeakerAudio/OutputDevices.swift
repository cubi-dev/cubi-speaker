import CoreAudio
import Darwin
import Foundation

/// One output-capable audio device.
public struct OutputDevice: Equatable, Sendable, Identifiable {
    public let id: AudioDeviceID
    public let uid: String
    public let name: String
    public let isBuiltIn: Bool

    public init(id: AudioDeviceID, uid: String, name: String, isBuiltIn: Bool) {
        self.id = id; self.uid = uid; self.name = name; self.isBuiltIn = isBuiltIn
    }
}

/// The Mac's output devices and its default output, kept current by CoreAudio listeners that
/// deliver on the main queue.
@MainActor public final class OutputDevices {
    /// Not hidden, not private, at least one output stream; built-in first, then by name.
    public private(set) var all: [OutputDevice] = []
    public private(set) var defaultDevice: OutputDevice?
    /// The device list or the default output changed.
    public var onChange: (() -> Void)?

    // Swift re-wraps `AudioObjectPropertyListenerBlock` into a fresh ObjC block on every call to
    // AudioObjectAdd/RemovePropertyListenerBlock, breaking pointer-identity removal in deinit.
    // Storing a single `@convention(block)` and calling the C symbols directly preserves identity.
    private typealias RawListenerBlock =
        @convention(block) (UInt32, UnsafePointer<AudioObjectPropertyAddress>) -> Void
    private typealias ListenerBlockFn =
        @convention(c) (AudioObjectID, UnsafePointer<AudioObjectPropertyAddress>, DispatchQueue?, RawListenerBlock) -> OSStatus

    // Written once in init on @MainActor and read in deinit after all references are gone.
    nonisolated(unsafe) private var listener: RawListenerBlock?

    public init() {
        refresh()
        let block = Self.makeListener(owner: self)
        listener = block
        guard let add = Self.addListenerBlock else {
            NSLog("OutputDevices: AudioObjectAddPropertyListenerBlock unavailable")
            return
        }
        for selector in Self.watchedSelectors {
            var address = Self.address(selector)
            let status = add(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block)
            if status != noErr { NSLog("OutputDevices: listener %u failed: %d", selector, status) }
        }
    }

    deinit {
        guard let listener, let remove = Self.removeListenerBlock else { return }
        for selector in Self.watchedSelectors {
            var address = Self.address(selector)
            _ = remove(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, listener)
        }
    }

    // MARK: Internal CoreAudio helper (used by AudioPlayer)

    /// `kAudioHardwarePropertyDefaultOutputDevice`, or nil when there is none.
    nonisolated static func defaultOutputDeviceID() -> AudioDeviceID? {
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = address(kAudioHardwarePropertyDefaultOutputDevice)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        guard status == noErr, id != kAudioObjectUnknown else { return nil }
        return id
    }

    // MARK: Private

    /// Re-reads the devices and the default output. Returns whether either changed.
    @discardableResult
    private func refresh() -> Bool {
        let previous = (all, defaultDevice)
        let ids = Self.deviceIDs()
        all = ids.compactMap(Self.describe).sorted {
            if $0.isBuiltIn != $1.isBuiltIn { return $0.isBuiltIn }
            let order = $0.name.localizedStandardCompare($1.name)
            if order != .orderedSame { return order == .orderedAscending }
            return $0.uid < $1.uid
        }
        let defaultID = Self.defaultOutputDeviceID()
        defaultDevice = defaultID.flatMap { id in all.first { $0.id == id } ?? Self.describe(id) }
        return previous.0 != all || previous.1 != defaultDevice
    }

    private nonisolated static let watchedSelectors = [kAudioHardwarePropertyDevices,
                                                       kAudioHardwarePropertyDefaultOutputDevice]

    private nonisolated static let addListenerBlock: ListenerBlockFn? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "AudioObjectAddPropertyListenerBlock")
            .map { unsafeBitCast($0, to: ListenerBlockFn.self) }

    private nonisolated static let removeListenerBlock: ListenerBlockFn? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "AudioObjectRemovePropertyListenerBlock")
            .map { unsafeBitCast($0, to: ListenerBlockFn.self) }

    /// Built outside the main actor's isolation so the block carries no executor check; it runs
    /// on the main queue because the listener was added with `DispatchQueue.main`.
    private nonisolated static func makeListener(owner: OutputDevices) -> RawListenerBlock {
        { [weak owner] _, _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    guard let owner else { return }
                    // Hidden and private devices (such as the per-process aggregate that
                    // AVAudioEngine creates) also fire this listener; skip no-op changes.
                    guard owner.refresh() else { return }
                    owner.onChange?()
                }
            } else {
                Task { @MainActor [weak owner] in
                    guard let owner else { return }
                    // Hidden and private devices (such as the per-process aggregate that
                    // AVAudioEngine creates) also fire this listener; skip no-op changes.
                    guard owner.refresh() else { return }
                    owner.onChange?()
                }
            }
        }
    }

    private nonisolated static func address(_ selector: AudioObjectPropertySelector,
                                            scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private nonisolated static func deviceIDs() -> [AudioDeviceID] {
        var address = address(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size))
    }

    private nonisolated static func describe(_ id: AudioDeviceID) -> OutputDevice? {
        guard outputStreamCount(id) > 0, !isHidden(id), !isPrivate(id),
              let uid = string(id, kAudioDevicePropertyDeviceUID),
              let name = string(id, kAudioObjectPropertyName) else { return nil }
        return OutputDevice(id: id, uid: uid, name: name,
                            isBuiltIn: uint32(id, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeBuiltIn)
    }

    private nonisolated static func outputStreamCount(_ id: AudioDeviceID) -> Int {
        var address = address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr else { return 0 }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }

    private nonisolated static func isHidden(_ id: AudioDeviceID) -> Bool {
        (uint32(id, kAudioDevicePropertyIsHidden) ?? 0) != 0
    }

    /// CoreAudio gives each process that opens an output unit a private aggregate device named
    /// `CADefaultDeviceAggregate-<pid>-0`, which is not hidden. Skip private aggregates and private
    /// endpoints; user-made Multi-Output and Aggregate devices are public and stay listed.
    private nonisolated static func isPrivate(_ id: AudioDeviceID) -> Bool {
        if (uint32(id, kAudioEndPointDevicePropertyIsPrivate) ?? 0) != 0 { return true }
        guard uint32(id, kAudioObjectPropertyClass) == kAudioAggregateDeviceClassID else { return false }
        var address = address(kAudioAggregateDevicePropertyComposition)
        var value: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return false }
        let composition = value.takeRetainedValue() as NSDictionary
        return (composition[kAudioAggregateDeviceIsPrivateKey] as? NSNumber)?.boolValue == true
    }

    private nonisolated static func uint32(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private nonisolated static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
