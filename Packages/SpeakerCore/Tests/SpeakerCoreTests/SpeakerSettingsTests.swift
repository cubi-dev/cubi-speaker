import Foundation
import Testing
@testable import SpeakerCore

private func makeSettings(_ configure: (inout SpeakerSettings) -> Void = { _ in }) -> SpeakerSettings {
    var settings = SpeakerSettings.defaults(computerName: "Mac")
    configure(&settings)
    return settings
}

private func makeStore() -> UserDefaults {
    UserDefaults(suiteName: UUID().uuidString)!
}

@Test func defaultsUseComputerName() {
    #expect(SpeakerSettings.defaults(computerName: "cubi’s MacBook Pro").speakerName == "cubi’s MacBook Pro Speaker")
}

@Test func defaultNameCutToFiftyBytes() {
    let n = SpeakerSettings.defaults(computerName: String(repeating: "ỏ", count: 60)).speakerName
    #expect(n.utf8.count <= 50)
    #expect(n.utf8.count > 46)
    #expect(n.allSatisfy { $0 == "ỏ" })
}

@Test func validation() {
    #expect(makeSettings { $0.speakerName = "" }.validationErrors == [.nameEmpty])
    #expect(makeSettings { $0.speakerName = String(repeating: "a", count: 51) }.validationErrors == [.nameTooLong(bytes: 51)])
    #expect(makeSettings { $0.speakerName = "a\nb" }.validationErrors == [.nameHasControlCharacters])
    #expect(makeSettings { $0.speakerName = "50%" }.validationErrors == [.nameHasPercent])
    #expect(makeSettings { $0.requirePassword = true; $0.password = "a\tb" }.validationErrors == [.passwordHasControlCharacters])
    #expect(SpeakerSettings.defaults(computerName: "Mac").validationErrors == [])
    // Exactly 50 bytes is fine: 16 characters of 3 bytes plus 2 ASCII bytes.
    #expect(makeSettings { $0.speakerName = String(repeating: "ỏ", count: 16) + "ab" }.validationErrors == [])
}

@Test func restartRules() {
    let base = makeSettings { settings in
        settings.requirePassword = true
        settings.password = "p"
    }
    func changed(_ configure: (inout SpeakerSettings) -> Void) -> SpeakerSettings {
        var settings = base
        configure(&settings)
        return settings
    }

    #expect(changed { $0.speakerName = "Other" }.needsRestart(comparedTo: base))
    #expect(changed { $0.password = "q" }.needsRestart(comparedTo: base))
    #expect(changed { $0.requirePassword = false }.needsRestart(comparedTo: base))
    #expect(changed { $0.startingVolumeDB = -10 }.needsRestart(comparedTo: base))
    #expect(changed { $0.allowTakeover = true }.needsRestart(comparedTo: base))
    #expect(changed { $0.binaryPathOverride = "/opt/homebrew/bin/shairport-sync" }.needsRestart(comparedTo: base))
    #expect(!changed { $0.output = OutputDeviceRef(uid: "uid", name: "Speakers") }.needsRestart(comparedTo: base))
    #expect(!changed { $0.notchStyle = .island }.needsRestart(comparedTo: base))
    #expect(!changed { $0.showOnLockScreen = false }.needsRestart(comparedTo: base))
    // Volume counts only when the rendered value changes: -24.04 renders -24.0, below -30 renders -30.0.
    #expect(!changed { $0.startingVolumeDB = -24.04 }.needsRestart(comparedTo: base))
    #expect(!changed { $0.startingVolumeDB = -45 }.needsRestart(comparedTo: changed { $0.startingVolumeDB = -30 }))

    let withoutPassword = makeSettings { $0.requirePassword = false }
    #expect(!withoutPassword.needsRestart(comparedTo: makeSettings { $0.requirePassword = true }))
}

@Test func jsonRoundTrip() {
    let store = makeStore()
    var original = SpeakerSettings.defaults(computerName: "Mac")
    original.binaryPathOverride = "/opt/homebrew/bin/shairport-sync"
    original.output = OutputDeviceRef(uid: "uid-1", name: "MacBook Pro Speakers")
    original.hideAfterSeconds = 6
    SettingsStore.save(original, to: store)
    #expect(SettingsStore.load(from: store, computerName: "Mac") == original)

    let plain = SpeakerSettings.defaults(computerName: "Other Mac")
    SettingsStore.save(plain, to: store)
    let loaded = SettingsStore.load(from: store, computerName: "Other Mac")
    #expect(loaded == plain)
    #expect(loaded.output == nil)
}

@Test func garbageJSONGivesDefaults() {
    let store = makeStore()
    store.set(Data("not json".utf8), forKey: SettingsStore.key)
    #expect(SettingsStore.load(from: store, computerName: "Mac") == SpeakerSettings.defaults(computerName: "Mac"))

    store.set(Data("[1,2]".utf8), forKey: SettingsStore.key)
    #expect(SettingsStore.load(from: store, computerName: "Mac") == SpeakerSettings.defaults(computerName: "Mac"))

    #expect(SettingsStore.load(from: makeStore(), computerName: "Mac") == SpeakerSettings.defaults(computerName: "Mac"))
}

@Test func missingKeysTakeDefaults() {
    let store = makeStore()
    store.set(Data(#"{"speakerName":"X","notchStyle":"bogus"}"#.utf8), forKey: SettingsStore.key)
    let loaded = SettingsStore.load(from: store, computerName: "Mac")
    #expect(loaded.speakerName == "X")
    #expect(loaded.notchStyle == .notch)
    var expected = SpeakerSettings.defaults(computerName: "Mac")
    expected.speakerName = "X"
    #expect(loaded == expected)

    let mistyped = makeStore()
    mistyped.set(Data(#"{"speakerName":42,"showInNotch":"yes"}"#.utf8), forKey: SettingsStore.key)
    let fallback = SettingsStore.load(from: mistyped, computerName: "Mac")
    #expect(fallback.speakerName == "Mac Speaker")
    #expect(fallback.showInNotch == true)
}

@Test func invalidStoredNameTakesDefault() {
    // Review 8-13 (Hy4 F1): a hand-edited name with % or a line break never reaches the renderer.
    let store = makeStore()
    store.set(Data(#"{"speakerName":"50% off\n","startingVolumeDB":-10}"#.utf8), forKey: SettingsStore.key)
    let loaded = SettingsStore.load(from: store, computerName: "Mac")
    #expect(loaded.speakerName == "Mac Speaker")
    #expect(loaded.startingVolumeDB == -10)
    #expect(loaded.validationErrors == [])
}
