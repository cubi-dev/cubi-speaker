import Testing
@testable import SpeakerCore

private let speakers = DeviceSummary(uid: "BuiltInSpeakerDevice", name: "MacBook Pro Speakers", isBuiltIn: true)
private let phones = DeviceSummary(uid: "USB-1", name: "AirPods Pro", isBuiltIn: false)

@Test func followUsesDefault() {
    // saved nil, default "USB-1": .follow(current: phones)
    #expect(OutputResolver.resolve(saved: nil, devices: [speakers, phones], defaultUID: "USB-1")
        == .follow(current: phones))
}

@Test func fixedWhenPresent() {
    // saved speakers: .fixed(speakers)
    let saved = OutputDeviceRef(uid: speakers.uid, name: speakers.name)
    #expect(OutputResolver.resolve(saved: saved, devices: [speakers, phones], defaultUID: phones.uid)
        == .fixed(speakers))
}

@Test func missingFallsBackToDefault() {
    // saved phones, devices [speakers], default speakers: .missing(saved: phones ref, playingOn: speakers)
    let saved = OutputDeviceRef(uid: phones.uid, name: phones.name)
    #expect(OutputResolver.resolve(saved: saved, devices: [speakers], defaultUID: speakers.uid)
        == .missing(saved: saved, playingOn: speakers))
}

@Test func returnsWhenDeviceComesBack() {
    // the same saved ref with devices [speakers, phones]: .fixed(phones)
    let saved = OutputDeviceRef(uid: phones.uid, name: phones.name)
    #expect(OutputResolver.resolve(saved: saved, devices: [speakers, phones], defaultUID: speakers.uid)
        == .fixed(phones))
}

@Test func savedDeviceMissingAtLaunch() {
    // Review Focus 4: saved ref, devices [], default nil: .missing(saved:, playingOn: nil)
    let saved = OutputDeviceRef(uid: phones.uid, name: phones.name)
    #expect(OutputResolver.resolve(saved: saved, devices: [], defaultUID: nil)
        == .missing(saved: saved, playingOn: nil))
}

@Test func pickerOrder() {
    // devices [phones, speakers], saved nil: ids ["follow", "BuiltInSpeakerDevice", "USB-1"]
    let items = OutputResolver.pickerItems(saved: nil, devices: [phones, speakers])
    #expect(items.map(\.id) == ["follow", "BuiltInSpeakerDevice", "USB-1"])
    // Connected devices report isConnected true.
    #expect(items == [
        .follow,
        .device(uid: "BuiltInSpeakerDevice", name: "MacBook Pro Speakers", isConnected: true),
        .device(uid: "USB-1", name: "AirPods Pro", isConnected: true),
    ])
}

@Test func wiredHeadphonesAreBuiltIn() {
    // wired = DeviceSummary(uid: "Wired-1", name: "External Headphones", isBuiltIn: true);
    // devices [phones, speakers, wired]: ids ["follow", "Wired-1", "BuiltInSpeakerDevice", "USB-1"]
    let wired = DeviceSummary(uid: "Wired-1", name: "External Headphones", isBuiltIn: true)
    let items = OutputResolver.pickerItems(saved: nil, devices: [phones, speakers, wired])
    #expect(items.map(\.id) == ["follow", "Wired-1", "BuiltInSpeakerDevice", "USB-1"])
}

@Test func pickerKeepsMissingSaved() {
    // saved "Old DAC" (uid "DAC-9") absent: last item == .device(uid: "DAC-9", name: "Old DAC", isConnected: false)
    let saved = OutputDeviceRef(uid: "DAC-9", name: "Old DAC")
    let items = OutputResolver.pickerItems(saved: saved, devices: [speakers, phones])
    #expect(items.last == .device(uid: "DAC-9", name: "Old DAC", isConnected: false))
}

@Test func pickerDoesNotDuplicateSavedDevice() {
    // A saved device that is present stays in its group once, never appended as disconnected.
    let saved = OutputDeviceRef(uid: phones.uid, name: phones.name)
    let items = OutputResolver.pickerItems(saved: saved, devices: [speakers, phones])
    #expect(items.map(\.id) == ["follow", "BuiltInSpeakerDevice", "USB-1"])
    #expect(items.count == 3)
}
