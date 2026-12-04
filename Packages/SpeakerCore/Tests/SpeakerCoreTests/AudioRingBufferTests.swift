import Foundation
import Testing
@testable import SpeakerCore

// MARK: - Helpers

/// Writes `frames` stereo frames with every sample set to `value`. Returns the frames stored.
@discardableResult
private func write(_ r: AudioRingBuffer, frames: Int, value: Int16) -> Int {
    let samples = [Int16](repeating: value, count: frames * PCMFormat.channels)
    return samples.withUnsafeBufferPointer { r.write($0) }
}

/// Renders `n` frames into fresh buffers, as the audio thread would.
private func render(_ r: AudioRingBuffer, _ n: Int) -> (left: [Float], right: [Float]) {
    var left = [Float](repeating: .nan, count: max(n, 1))
    var right = [Float](repeating: .nan, count: max(n, 1))
    left.withUnsafeMutableBufferPointer { l in
        right.withUnsafeMutableBufferPointer { rr in
            r.render(left: l.baseAddress!, right: rr.baseAddress!, frames: n)
        }
    }
    return (Array(left.prefix(max(n, 0))), Array(right.prefix(max(n, 0))))
}

// MARK: - Tests

@Test func silentUntilPrimed() {
    let r = AudioRingBuffer(); write(r, frames: 4_409, value: 16_384)
    let silent = render(r, 512)
    #expect(silent.left.allSatisfy { $0 == 0 }); #expect(silent.right.allSatisfy { $0 == 0 })
    #expect(!r.isPrimed); #expect(r.level == 0)
    write(r, frames: 1, value: 16_384)
    let playing = render(r, 512)
    #expect(playing.left.first == 0.5); #expect(playing.right.first == 0.5); #expect(r.isPrimed)
}

@Test func underrunPlaysSilenceAndPrimesAgain() {
    let r = AudioRingBuffer(); write(r, frames: 4_410, value: 16_384)
    _ = render(r, 4_410)
    let u = render(r, 512)
    #expect(u.left.allSatisfy { $0 == 0 }); #expect(u.right.allSatisfy { $0 == 0 })
    #expect(r.underrunCount == 1); #expect(!r.isPrimed)
    write(r, frames: 4_409, value: 16_384)
    let waiting = render(r, 512)
    #expect(waiting.left.allSatisfy { $0 == 0 }); #expect(waiting.right.allSatisfy { $0 == 0 })
    #expect(!r.isPrimed)
    write(r, frames: 1, value: 16_384)
    let resumed = render(r, 512)
    #expect(resumed.left.first == 0.5); #expect(resumed.right.first == 0.5); #expect(r.isPrimed)
}

@Test func underrunCopiesWhatIsThere() {
    let r = AudioRingBuffer(); write(r, frames: 4_410, value: 16_384)
    _ = render(r, 4_210)                     // 200 frames left, below the band, so no repeat path
    let out = render(r, 512)
    #expect(out.left.prefix(200).allSatisfy { $0 == 0.5 })
    #expect(out.right.prefix(200).allSatisfy { $0 == 0.5 })
    #expect(out.left.dropFirst(200).allSatisfy { $0 == 0 })
    #expect(out.right.dropFirst(200).allSatisfy { $0 == 0 })
    #expect(r.underrunCount == 1); #expect(!r.isPrimed); #expect(r.fillFrames == 0)
}

@Test func overfillTrimsToTarget() {
    // Oldest frames are dropped down to targetFrames; newest 4_410 survive.
    let r = AudioRingBuffer()
    write(r, frames: 15_590, value: 8_192)
    write(r, frames: 4_410, value: 16_384)
    let out = render(r, 512)
    #expect(out.left.allSatisfy { $0 == 0.5 }); #expect(out.right.allSatisfy { $0 == 0.5 })
    #expect(r.fillFrames == 4_410 - 512)
}

@Test func fullBufferDropsNewest() {
    let r = AudioRingBuffer()
    #expect(write(r, frames: 50_000, value: 8_192) == 44_100)
    #expect(write(r, frames: 1, value: 4_096) == 0)

    // Small buffer with trim disabled at capacity so we can verify oldest stay and newest drop.
    let small = AudioRingBuffer(capacityFrames: 8, targetFrames: 4, trimAboveFrames: 8, driftBandFrames: 0)
    #expect(write(small, frames: 6, value: 16_384) == 6)
    #expect(write(small, frames: 4, value: 8_192) == 2)
    #expect(write(small, frames: 1, value: 4_096) == 0)
    let out = render(small, 8)
    #expect(out.left == [Float](repeating: 0.5, count: 6) + [Float](repeating: 0.25, count: 2))
    #expect(out.right == out.left)
}

@Test func emptyAndOddWrites() {
    let r = AudioRingBuffer()
    let empty: [Int16] = []
    #expect(empty.withUnsafeBufferPointer { r.write($0) } == 0)
    let five: [Int16] = [1, 2, 3, 4, 5]      // 2 whole stereo frames, trailing odd sample ignored
    #expect(five.withUnsafeBufferPointer { r.write($0) } == 2)
    #expect(r.fillFrames == 2)
}

@Test func wrapsAroundCapacity() {
    // Push the positions past the end of storage several times; samples must come out in order.
    // Fill before each render stays at the 4_410 target, so neither drift path runs.
    let r = AudioRingBuffer()
    var next: Int16 = 0
    var expectedLeft: [Float] = [], expectedRight: [Float] = []
    var gotLeft: [Float] = [], gotRight: [Float] = []
    func push(_ frames: Int) {
        var samples: [Int16] = []
        for _ in 0..<frames {
            samples.append(next); samples.append(0 &- next)
            expectedLeft.append(floatSample(next)); expectedRight.append(floatSample(0 &- next))
            next &+= 7
        }
        samples.withUnsafeBufferPointer { #expect(r.write($0) == frames) }
    }
    push(4_410)
    for _ in 0..<200 {                       // 200 × 512 = 102_400 frames, more than twice the capacity
        let out = render(r, 512)
        gotLeft += out.left; gotRight += out.right
        push(512)
    }
    #expect(gotLeft == Array(expectedLeft.prefix(gotLeft.count)))
    #expect(gotRight == Array(expectedRight.prefix(gotRight.count)))
    #expect(r.underrunCount == 0)
}

@Test(arguments: [200e-6, -200e-6]) func driftStaysInBand(ppm: Double) {
    // Simulate 300 s: producer writes 352-frame packets at 44_100 * (1 + ppm) frames/s,
    // consumer renders 512-frame blocks at 44_100 frames/s, interleaved by simulated time.
    // 300 s of drift is about 2_646 frames, more than the band, so the test fails without correction.
    let r = AudioRingBuffer()
    let packet = [Int16](repeating: 8_192, count: 352 * PCMFormat.channels)
    let producerStep = 352.0 / (44_100.0 * (1 + ppm))
    let consumerStep = 512.0 / 44_100.0
    let left = UnsafeMutablePointer<Float>.allocate(capacity: 512)
    let right = UnsafeMutablePointer<Float>.allocate(capacity: 512)
    defer { left.deallocate(); right.deallocate() }

    var nextWrite = 0.0, nextRender = 0.0
    var minFill = Int.max, maxFill = Int.min
    var underrunsAfterPriming = 0
    var primedOnce = false
    while nextRender < 300 {
        if nextWrite <= nextRender {
            packet.withUnsafeBufferPointer { _ = r.write($0) }
            nextWrite += producerStep
        } else {
            if nextRender >= 2 {
                minFill = min(minFill, r.fillFrames); maxFill = max(maxFill, r.fillFrames)
            }
            let before = r.underrunCount
            r.render(left: left, right: right, frames: 512)
            if primedOnce { underrunsAfterPriming += r.underrunCount - before }
            if r.isPrimed { primedOnce = true }
            nextRender += consumerStep
        }
    }
    #expect(primedOnce)
    #expect(minFill <= maxFill)
    #expect(minFill >= 4_410 - 1_102, "min fill \(minFill)")
    #expect(maxFill <= 4_410 + 1_102, "max fill \(maxFill)")
    #expect(underrunsAfterPriming == 0)
}

@Test func levelIsRMS() {
    let r = AudioRingBuffer(); write(r, frames: 4_410, value: 16_384); _ = render(r, 512)
    #expect(abs(r.level - 0.5) < 0.01)

    // Asymmetric channels: L = 0.5, R = 0 -> stereo RMS = sqrt((0.25 + 0) / 2) = 0.5 / sqrt(2)
    let r2 = AudioRingBuffer()
    var asym: [Int16] = []
    asym.reserveCapacity(4_410 * 2)
    for _ in 0..<4_410 { asym.append(16_384); asym.append(0) }
    asym.withUnsafeBufferPointer { _ = r2.write($0) }
    _ = render(r2, 512)
    let expected: Float = 0.5 / Float(2.0).squareRoot()
    #expect(abs(r2.level - expected) < 0.001)
}

@Test func discardKeepsProducerWorking() {   // B4 of the plan review
    let r = AudioRingBuffer(); write(r, frames: 5_000, value: 16_384); _ = render(r, 512)
    r.discardBuffered()
    #expect(r.fillFrames == 0); #expect(!r.isPrimed); #expect(r.level == 0)
    write(r, frames: 4_410, value: 16_384)
    let out = render(r, 512)
    #expect(out.left.first == 0.5); #expect(out.right.first == 0.5)
}

@Test func resetBetweenStreams() {   // Review Focus 1
    let r = AudioRingBuffer()
    write(r, frames: 4_410, value: 1_000)
    _ = render(r, 4_410)
    _ = render(r, 512)                       // cause an underrun on the old stream
    #expect(r.underrunCount == 1)
    write(r, frames: 5_000, value: 1_000)
    _ = render(r, 512)
    r.reset()
    #expect(r.fillFrames == 0); #expect(!r.isPrimed); #expect(r.level == 0); #expect(r.underrunCount == 0)
    // New stream produces only new samples, no stale frames from the old stream.
    write(r, frames: 4_410, value: 16_384)
    let out = render(r, 512)
    #expect(out.left.allSatisfy { $0 == 0.5 }); #expect(out.right.allSatisfy { $0 == 0.5 })
}

@Test func tinyAndNonPositiveBlocksAreSafe() {
    let r = AudioRingBuffer(); write(r, frames: 6_000, value: 1)
    // frames == 0 or < 0 above the drift band must not prime, trim, or move readPosition.
    _ = render(r, 0)
    #expect(!r.isPrimed); #expect(r.fillFrames == 6_000); #expect(r.level == 0)
    _ = render(r, -100)
    #expect(!r.isPrimed); #expect(r.fillFrames == 6_000); #expect(r.level == 0)

    let r2 = AudioRingBuffer(); write(r2, frames: 4_410, value: 1)
    _ = render(r2, 900)                      // primed; fill 3_510 is below the drift band
    _ = render(r2, 1)                        // the repeat path needs frames >= 2, so this copies one frame
    #expect(r2.fillFrames == 3_509); #expect(r2.underrunCount == 0)
    _ = render(r2, 0); #expect(r2.level == 0); #expect(r2.fillFrames == 3_509)
    _ = render(r2, -50); #expect(r2.level == 0); #expect(r2.fillFrames == 3_509)
}

@Test func driftRepeatsLastFrame() {
    // Below the band: copy frames - 1 and repeat the last one, so the fill drops by one less.
    let r = AudioRingBuffer()
    var samples: [Int16] = []
    for i in 0..<4_410 { samples.append(Int16(i % 1_000)); samples.append(Int16(-(i % 1_000))) }
    samples.withUnsafeBufferPointer { _ = r.write($0) }
    _ = render(r, 1_000)                     // primed, fill 3_410, below 3_528
    let out = render(r, 4)
    #expect(out.left == [0, 1, 2, 2].map { floatSample(Int16($0)) })
    #expect(out.right == [0, -1, -2, -2].map { floatSample(Int16($0)) })
    #expect(r.fillFrames == 3_407)
}

@Test func driftSkipsOneFrame() {
    // Above the band: skip one frame before copying.
    let r = AudioRingBuffer()
    var samples: [Int16] = []
    for i in 0..<6_000 { samples.append(Int16(i % 1_000)); samples.append(Int16(-(i % 1_000))) }
    samples.withUnsafeBufferPointer { _ = r.write($0) }
    let out = render(r, 4)                   // fill 6_000 > 5_292
    #expect(out.left == [1, 2, 3, 4].map { floatSample(Int16($0)) })
    #expect(out.right == [-1, -2, -3, -4].map { floatSample(Int16($0)) })
    #expect(r.fillFrames == 6_000 - 5)
}

@Test func overflowCountsDroppedFrames() {   // Round 3 review C3
    let r = AudioRingBuffer(capacityFrames: 100, targetFrames: 10, trimAboveFrames: 50, driftBandFrames: 2)
    #expect(write(r, frames: 90, value: 1) == 90)
    #expect(r.droppedFrames == 0)
    #expect(write(r, frames: 25, value: 1) == 10)
    #expect(r.droppedFrames == 15)
    r.reset()
    #expect(r.droppedFrames == 0)
}
