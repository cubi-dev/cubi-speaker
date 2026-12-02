import Foundation
import Testing
@testable import SpeakerCore

private let threeFrames: [Int16] = [1, -1, 32_767, -32_768, 256, -256]

/// Raw bytes as Shairport Sync writes them. Apple silicon is little endian, like `S16_LE`.
private func bytes(_ s: [Int16]) -> Data { s.withUnsafeBytes { Data($0) } }

@Test func splitAtEveryByteOffset() {
    for i in 0...12 {
        var j = PCMFrameJoiner()
        let d = bytes(threeFrames)
        let out = j.samples(from: d.prefix(i)) + j.samples(from: d.dropFirst(i))
        #expect(out == threeFrames, "split at \(i)")
    }
}

@Test func oddLeftoverKept() {
    var j = PCMFrameJoiner(); let d = bytes([5, 6, 7, 8])
    #expect(j.samples(from: d.prefix(5)) == [5, 6])
    #expect(j.samples(from: d.dropFirst(5)) == [7, 8])
}

@Test func oneByteChunksWithNonZeroStartIndexSlices() {
    var j = PCMFrameJoiner()
    let padded = Data([0xAA, 0xBB, 0xCC]) + bytes(threeFrames)
    var out: [Int16] = []
    #expect(j.samples(from: Data()).isEmpty)
    for offset in 3..<padded.count {
        let slice = padded[offset..<(offset + 1)]
        #expect(slice.startIndex == offset)
        out += j.samples(from: slice)
    }
    #expect(out == threeFrames)
}

@Test func explicitLittleEndianDecoding() {
    var j = PCMFrameJoiner()
    let raw = Data([0x34, 0x12, 0x00, 0x80, 0xFF, 0x7F, 0x00, 0x00])
    #expect(j.samples(from: raw) == [0x1234, -32_768, 32_767, 0])
}

@Test func resetDropsLeftover() {
    var j = PCMFrameJoiner()
    _ = j.samples(from: bytes([9, 9]).prefix(3)); j.reset()
    #expect(j.samples(from: bytes([1, 2])) == [1, 2])
}

@Test func floatConversion() {
    #expect(floatSample(-32_768) == -1.0); #expect(floatSample(0) == 0)
    #expect(floatSample(32_767) == 32_767.0 / 32_768.0)
}
