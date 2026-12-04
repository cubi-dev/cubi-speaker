import Foundation

public enum NotchStyle: String, Codable, Sendable {
    case notch, island
}

public struct OutputDeviceRef: Codable, Equatable, Sendable {
    public var uid: String
    public var name: String

    public init(uid: String, name: String) {
        self.uid = uid
        self.name = name
    }
}

public struct SpeakerSettings: Encodable, Equatable, Sendable {
    public var turnOnWhenAppStarts = true
    public var binaryPathOverride: String? = nil
    public var speakerName: String
    public var requirePassword = false
    public var password = ""
    public var startingVolumeDB = -24.0
    public var allowTakeover = false
    /// nil means "Follow Mac output".
    public var output: OutputDeviceRef? = nil
    public var showInNotch = true
    public var notchStyle = NotchStyle.notch
    /// nil means Never; otherwise 3, 6, or 10.
    public var hideAfterSeconds: Int? = nil
    public var showTitleInMenuBar = false
    public var notifyWhenDeviceStarts = true
    public var showOnLockScreen = true

    public static func defaults(computerName: String) -> SpeakerSettings {
        SpeakerSettings(speakerName: fitting("\(computerName) Speaker"))
    }

    public var validationErrors: [SettingsError] {
        var errors: [SettingsError] = []
        let bytes = speakerName.utf8.count
        if speakerName.isEmpty {
            errors.append(.nameEmpty)
        }
        if bytes > SpeakerSettings.maxNameBytes {
            errors.append(.nameTooLong(bytes: bytes))
        }
        if SpeakerSettings.hasControlCharacters(speakerName) {
            errors.append(.nameHasControlCharacters)
        }
        if speakerName.contains("%") {
            errors.append(.nameHasPercent)
        }
        if SpeakerSettings.hasControlCharacters(password) {
            errors.append(.passwordHasControlCharacters)
        }
        return errors
    }

    public var effectivePassword: String {
        requirePassword ? password : ""
    }

    public func needsRestart(comparedTo old: SpeakerSettings) -> Bool {
        speakerName != old.speakerName
            || effectivePassword != old.effectivePassword
            || ShairportConfigRenderer.volumeText(startingVolumeDB)
                != ShairportConfigRenderer.volumeText(old.startingVolumeDB)
            || allowTakeover != old.allowTakeover
            || binaryPathOverride != old.binaryPathOverride
    }

    private static let maxNameBytes = 50

    /// Shairport Sync allows 50 characters; counting UTF-8 bytes is the safe side
    /// for Vietnamese, so whole `Character`s are dropped from the end.
    private static func fitting(_ name: String) -> String {
        guard name.utf8.count > maxNameBytes else { return name }
        var fitted = ""
        var bytes = 0
        for character in name {
            let width = String(character).utf8.count
            if bytes + width > maxNameBytes { break }
            fitted.append(character)
            bytes += width
        }
        return fitted
    }

    private static func hasControlCharacters(_ value: String) -> Bool {
        value.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }
}

public enum SettingsError: Equatable, Sendable {
    case nameEmpty
    case nameTooLong(bytes: Int)
    case nameHasControlCharacters
    case nameHasPercent
    case passwordHasControlCharacters
}

public enum SettingsStore {
    public static let key = "settings.v1"

    public static func load(from defaults: UserDefaults, computerName: String) -> SpeakerSettings {
        var settings = SpeakerSettings.defaults(computerName: computerName)
        guard let data = defaults.data(forKey: key),
              let partial = try? JSONDecoder().decode(PartialSettings.self, from: data)
        else { return settings }
        settings.apply(partial)
        // A hand-edited name that fails validation never reaches the config renderer.
        let nameErrors = settings.validationErrors.filter { $0 != .passwordHasControlCharacters }
        if !nameErrors.isEmpty {
            settings.speakerName = SpeakerSettings.defaults(computerName: computerName).speakerName
        }
        return settings
    }

    public static func save(_ settings: SpeakerSettings, to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: key)
    }
}

/// Every property is optional and read leniently, so a mistyped value falls back
/// to the default instead of losing the whole settings file.
private struct PartialSettings: Decodable {
    var turnOnWhenAppStarts: Bool?
    var binaryPathOverride: String?
    var speakerName: String?
    var requirePassword: Bool?
    var password: String?
    var startingVolumeDB: Double?
    var allowTakeover: Bool?
    var output: OutputDeviceRef?
    var showInNotch: Bool?
    var notchStyle: NotchStyle?
    var hideAfterSeconds: Int?
    var showTitleInMenuBar: Bool?
    var notifyWhenDeviceStarts: Bool?
    var showOnLockScreen: Bool?

    private enum CodingKeys: String, CodingKey {
        case turnOnWhenAppStarts, binaryPathOverride, speakerName, requirePassword, password
        case startingVolumeDB, allowTakeover, output, showInNotch, notchStyle
        case hideAfterSeconds, showTitleInMenuBar, notifyWhenDeviceStarts, showOnLockScreen
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        turnOnWhenAppStarts = try? container.decodeIfPresent(Bool.self, forKey: .turnOnWhenAppStarts)
        binaryPathOverride = try? container.decodeIfPresent(String.self, forKey: .binaryPathOverride)
        speakerName = try? container.decodeIfPresent(String.self, forKey: .speakerName)
        requirePassword = try? container.decodeIfPresent(Bool.self, forKey: .requirePassword)
        password = try? container.decodeIfPresent(String.self, forKey: .password)
        startingVolumeDB = try? container.decodeIfPresent(Double.self, forKey: .startingVolumeDB)
        allowTakeover = try? container.decodeIfPresent(Bool.self, forKey: .allowTakeover)
        output = try? container.decodeIfPresent(OutputDeviceRef.self, forKey: .output)
        showInNotch = try? container.decodeIfPresent(Bool.self, forKey: .showInNotch)
        notchStyle = try? container.decodeIfPresent(NotchStyle.self, forKey: .notchStyle)
        hideAfterSeconds = try? container.decodeIfPresent(Int.self, forKey: .hideAfterSeconds)
        showTitleInMenuBar = try? container.decodeIfPresent(Bool.self, forKey: .showTitleInMenuBar)
        notifyWhenDeviceStarts = try? container.decodeIfPresent(Bool.self, forKey: .notifyWhenDeviceStarts)
        showOnLockScreen = try? container.decodeIfPresent(Bool.self, forKey: .showOnLockScreen)
    }
}

private extension SpeakerSettings {
    mutating func apply(_ partial: PartialSettings) {
        if let value = partial.turnOnWhenAppStarts { turnOnWhenAppStarts = value }
        if let value = partial.binaryPathOverride { binaryPathOverride = value }
        if let value = partial.speakerName { speakerName = value }
        if let value = partial.requirePassword { requirePassword = value }
        if let value = partial.password { password = value }
        if let value = partial.startingVolumeDB { startingVolumeDB = value }
        if let value = partial.allowTakeover { allowTakeover = value }
        if let value = partial.output { output = value }
        if let value = partial.showInNotch { showInNotch = value }
        if let value = partial.notchStyle { notchStyle = value }
        if let value = partial.hideAfterSeconds { hideAfterSeconds = value }
        if let value = partial.showTitleInMenuBar { showTitleInMenuBar = value }
        if let value = partial.notifyWhenDeviceStarts { notifyWhenDeviceStarts = value }
        if let value = partial.showOnLockScreen { showOnLockScreen = value }
    }
}
