import Foundation

/// One output device as the app sees it, mapped from `SpeakerAudio.OutputDevice`.
public struct DeviceSummary: Equatable, Sendable {
    public let uid: String
    public let name: String
    public let isBuiltIn: Bool

    public init(uid: String, name: String, isBuiltIn: Bool) {
        self.uid = uid
        self.name = name
        self.isBuiltIn = isBuiltIn
    }
}

/// What the audio engine should play on.
public enum OutputResolution: Equatable, Sendable {
    /// Follow the Mac's default output device; `current` is that device right now, if any.
    case follow(current: DeviceSummary?)
    /// Play on the saved device.
    case fixed(DeviceSummary)
    /// The saved device is gone; play on `playingOn` (the default device) until it returns.
    case missing(saved: OutputDeviceRef, playingOn: DeviceSummary?)
}

/// One row of the output picker. `SpeakerCore` holds no copy; the view localizes `.follow`.
public enum OutputPickerItem: Equatable, Sendable, Identifiable {
    case follow
    case device(uid: String, name: String, isConnected: Bool)

    public var id: String {
        switch self {
        case .follow:
            "follow"
        case let .device(uid, _, _):
            uid
        }
    }
}

public enum OutputResolver {
    /// `saved` nil means "Follow Mac output"; a saved UID that is absent falls back to the default
    /// device and reports the missing one, and it wins again as soon as it reappears.
    public static func resolve(saved: OutputDeviceRef?,
                               devices: [DeviceSummary],
                               defaultUID: String?) -> OutputResolution {
        let defaultDevice = devices.first { $0.uid == defaultUID }
        guard let saved else { return .follow(current: defaultDevice) }
        if let device = devices.first(where: { $0.uid == saved.uid }) {
            return .fixed(device)
        }
        return .missing(saved: saved, playingOn: defaultDevice)
    }

    /// `.follow` first, then built-in devices by name, then the rest by name, then the saved device
    /// if it is absent from `devices`, marked not connected.
    public static func pickerItems(saved: OutputDeviceRef?, devices: [DeviceSummary]) -> [OutputPickerItem] {
        let builtIn = devices.filter(\.isBuiltIn).sorted(by: nameOrder)
        let others = devices.filter { !$0.isBuiltIn }.sorted(by: nameOrder)
        var items: [OutputPickerItem] = [.follow]
        items += (builtIn + others).map {
            .device(uid: $0.uid, name: $0.name, isConnected: true)
        }
        if let saved, !devices.contains(where: { $0.uid == saved.uid }) {
            items.append(.device(uid: saved.uid, name: saved.name, isConnected: false))
        }
        return items
    }

    /// `localizedStandardCompare` naturally sorts "External Headphones" before "MacBook Pro
    /// Speakers"; the UID tie-break keeps the order stable for duplicate names.
    private static func nameOrder(_ lhs: DeviceSummary, _ rhs: DeviceSummary) -> Bool {
        switch lhs.name.localizedStandardCompare(rhs.name) {
        case .orderedAscending:
            true
        case .orderedDescending:
            false
        case .orderedSame:
            lhs.uid < rhs.uid
        }
    }
}
