import Foundation
import Testing
@testable import SpeakerCore

private func decode(_ type: String, _ code: String, _ text: String) -> MetadataEvent? {
    decode(type, code, data: Data(text.utf8))
}

private func decode(_ type: String, _ code: String, data: Data?) -> MetadataEvent? {
    MetadataEventDecoder.decode(MetadataItem(type: FourCC(type), code: FourCC(code), data: data))
}

private func progress(_ text: String) -> PlaybackProgress? {
    guard case .progress(let p)? = decode("ssnc", "prgr", text) else { return nil }
    return p
}

@Test func volume() {
    guard case .volume(let v)? = decode("ssnc", "pvol", "-3.12,-5.02,-96.30,0.00") else { Issue.record(); return }
    #expect(v.airplayDB == -3.12)
    #expect(abs(v.fraction - 0.896) < 0.001)
    #expect(!v.isMuted)
}

@Test func mutedVolume() {
    guard case .volume(let v)? = decode("ssnc", "pvol", "-144.00,0.00,-96.30,0.00") else { Issue.record(); return }
    #expect(v.isMuted)
    #expect(v.fraction == 0)
}

@Test func progress() {
    let p = progress("1000/45100/442000")
    #expect(p?.elapsed == 1.0)
    #expect(p?.duration == 10.0)
}

@Test func progressWrapsAround() {
    let p = progress("4294960000/36804/433704")
    #expect(p?.elapsed == 1.0)
    #expect(p?.duration == 10.0)
}

@Test func progressBeforeStartIsZero() {
    #expect(progress("45100/1000/442000")?.elapsed == 0)
}

@Test func zeroDuration() {
    #expect(progress("1000/1000/1000")?.duration == 0)
}

@Test func trackBatch() {
    #expect(decode("ssnc", "mdst", "1234567") == .trackBatchBegan)
    #expect(decode("ssnc", "mden", "1234567") == .trackBatchEnded)
    #expect(decode("ssnc", "pcst", "1234567") == nil)
    #expect(decode("ssnc", "pcen", "1234567") == nil)
}

@Test func artworkKinds() {
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
    let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])
    #expect(decode("ssnc", "PICT", data: jpeg) == .artwork(jpeg))
    #expect(decode("ssnc", "PICT", data: png) == .artwork(png))
    #expect(decode("ssnc", "PICT", data: Data()) == .artwork(nil))
    #expect(decode("ssnc", "PICT", data: nil) == .artwork(nil))
    #expect(decode("ssnc", "PICT", "hello") == nil)
}

@Test func pauseWithPayload() {
    #expect(decode("ssnc", "pfls", "1234567") == .paused)
    #expect(decode("ssnc", "prsm", data: nil) == .resumed)
    #expect(decode("ssnc", "pffr", data: nil) == .resumed)
}

@Test func emptyTextIsMissing() {
    for (type, code) in [("core", "minm"), ("core", "asar"), ("core", "asal"), ("ssnc", "snam"), ("ssnc", "daid")] {
        #expect(decode(type, code, data: Data()) == nil, "\(type)/\(code) empty")
        #expect(decode(type, code, data: nil) == nil, "\(type)/\(code) without data")
    }
}

@Test func senderID() {
    #expect(decode("ssnc", "daid", "ABCD1234") == .senderID("ABCD1234"))
}

@Test func mapsCodes() {
    #expect(decode("core", "minm", "Song") == .title("Song"))
    #expect(decode("core", "asar", "Singer") == .artist("Singer"))
    #expect(decode("core", "asal", "Record") == .album("Record"))
    #expect(decode("ssnc", "snam", "Phone") == .deviceName("Phone"))
    #expect(decode("ssnc", "pbeg", data: nil) == .sessionBegan)
    #expect(decode("ssnc", "pend", data: nil) == .sessionEnded)
    #expect(decode("ssnc", "prsm", data: nil) == .resumed)
    #expect(decode("core", "caps", data: Data([1])) == nil)
    // The same code under the other type is not an event.
    #expect(decode("ssnc", "minm", "Song") == nil)
}

@Test func negativeDurationIsZero() {
    #expect(progress("45100/45100/1000")?.duration == 0)
}

@Test func volumeClampsBoundaries() {
    let belowFloor = SenderVolume(airplayDB: -50)
    #expect(!belowFloor.isMuted)
    #expect(belowFloor.fraction == 0)
    #expect(SenderVolume(airplayDB: -30).fraction == 0)
    #expect(SenderVolume(airplayDB: 0).fraction == 1)
    #expect(SenderVolume(airplayDB: 3).fraction == 1)
}

@Test func malformedNumbersAreNotEvents() {
    #expect(decode("ssnc", "prgr", "1000/bad/45100/442000") == nil)
    #expect(decode("ssnc", "prgr", "1000//45100") == nil)
    #expect(decode("ssnc", "pvol", "nan,0.00,-96.30,0.00") == nil)
    #expect(decode("ssnc", "pvol", "inf,0.00,-96.30,0.00") == nil)
}
