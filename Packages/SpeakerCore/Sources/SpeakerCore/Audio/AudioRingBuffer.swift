import SpeakerCoreAtomics

/// Single-producer, single-consumer ring of stereo Float32 frames between the stdout reader and
/// the audio render block. Lock-free: every value shared across threads is an `sc_atomic_i64`.
///
/// - The producer (the stdout reader queue) only calls `write`.
/// - The consumer (the render block) only calls `render`. `discardBuffered` is consumer side too
///   and runs while the engine is stopped. `reset` runs only once both sides have stopped.
///
/// Positions are monotonic frame counters, so fill is write minus read. The producer is the only
/// writer of the write position and the consumer the only writer of the read position.
public final class AudioRingBuffer: @unchecked Sendable {
    private let capacityFrames: Int
    private let targetFrames: Int
    private let trimAboveFrames: Int
    private let driftBandFrames: Int

    private let storage: UnsafeMutablePointer<Float>   // interleaved L, R (2 floats per frame)
    private let writePosition: OpaquePointer
    private let readPosition: OpaquePointer
    private let primed: OpaquePointer
    private let underruns: OpaquePointer
    private let levelBits: OpaquePointer
    private let dropped: OpaquePointer

    public init(capacityFrames: Int = 44_100, targetFrames: Int = 4_410,
                trimAboveFrames: Int = 13_230, driftBandFrames: Int = 882) {
        precondition(capacityFrames > 0 && targetFrames > 0 && targetFrames <= trimAboveFrames
                     && trimAboveFrames <= capacityFrames && driftBandFrames >= 0
                     && driftBandFrames < targetFrames, "invalid AudioRingBuffer sizes")
        self.capacityFrames = capacityFrames
        self.targetFrames = targetFrames
        self.trimAboveFrames = trimAboveFrames
        self.driftBandFrames = driftBandFrames
        let samples = capacityFrames * PCMFormat.channels
        storage = .allocate(capacity: samples)
        storage.initialize(repeating: 0, count: samples)
        writePosition = Self.makeAtomic()
        readPosition = Self.makeAtomic()
        primed = Self.makeAtomic()
        underruns = Self.makeAtomic()
        levelBits = Self.makeAtomic()
        dropped = Self.makeAtomic()
    }

    deinit {
        sc_atomic_i64_destroy(writePosition)
        sc_atomic_i64_destroy(readPosition)
        sc_atomic_i64_destroy(primed)
        sc_atomic_i64_destroy(underruns)
        sc_atomic_i64_destroy(levelBits)
        sc_atomic_i64_destroy(dropped)
        storage.deinitialize(count: capacityFrames * PCMFormat.channels)
        storage.deallocate()
    }

    // MARK: Producer

    /// Stores interleaved L, R samples, converted to Float32. Producer only.
    /// Returns the frames stored, fewer than offered when the ring is full (the newest are dropped).
    @discardableResult
    public func write(_ samples: UnsafeBufferPointer<Int16>) -> Int {
        let offered = samples.count / 2
        let w = Int(sc_atomic_i64_load(writePosition))
        let r = Int(sc_atomic_i64_load(readPosition))
        let n = max(min(offered, capacityFrames - (w - r)), 0)
        if n < offered {
            // Producer is the only writer of `dropped`, so load plus store is enough.
            sc_atomic_i64_store(dropped, sc_atomic_i64_load(dropped) + Int64(offered - n))
        }
        guard n > 0 else { return 0 }
        var frame = 0
        while frame < n {
            let slot = (w + frame) % capacityFrames
            let run = min(n - frame, capacityFrames - slot)
            let dst = storage + slot * 2
            let src = frame * 2
            let sampleCount = run * 2
            var i = 0
            while i < sampleCount {
                dst[i] = floatSample(samples[src + i])
                i += 1
            }
            frame += run
        }
        sc_atomic_i64_store(writePosition, Int64(w + n))
        return n
    }

    // MARK: Consumer

    /// Fills `frames` frames of non-interleaved output. Consumer only; real-time safe even in
    /// Debug builds: no locks, no allocation, no Swift concurrency, no Range iterator metadata.
    public func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        guard frames > 0 else {
            storeLevel(0)
            return
        }

        let w = Int(sc_atomic_i64_load(writePosition))
        var r = Int(sc_atomic_i64_load(readPosition))
        var fill = w - r

        // Trim: bound the latency after an overfill, for example while the engine restarted.
        if fill > trimAboveFrames {
            r = w - targetFrames
            fill = targetFrames
            sc_atomic_i64_store(readPosition, Int64(r))
        }

        // Priming: silence until the target is buffered, then play this block.
        if sc_atomic_i64_load(primed) == 0 {
            guard fill >= targetFrames else {
                zero(left, count: frames)
                zero(right, count: frames)
                storeLevel(0)
                return
            }
            sc_atomic_i64_store(primed, 1)
        }

        var copied: Int
        if fill > targetFrames + driftBandFrames && fill >= frames + 1 {
            // Ahead of the device clock: skip one frame.
            r += 1
            copy(from: r, count: frames, left: left, right: right)
            copied = frames
        } else if fill < targetFrames - driftBandFrames && fill >= frames && frames >= 2 {
            // Behind: play frames - 1 and repeat the last one.
            copy(from: r, count: frames - 1, left: left, right: right)
            left[frames - 1] = left[frames - 2]
            right[frames - 1] = right[frames - 2]
            copied = frames - 1
        } else if fill < frames {
            // Underrun: play what is there, then silence, and prime again.
            copied = max(fill, 0)
            copy(from: r, count: copied, left: left, right: right)
            zero(left + copied, count: frames - copied)
            zero(right + copied, count: frames - copied)
            // Clear `primed` first: a reader that loads the count, then `isPrimed`, and sees the
            // new count is then guaranteed to see `primed == false` (release/acquire order).
            sc_atomic_i64_store(primed, 0)
            sc_atomic_i64_store(underruns, sc_atomic_i64_load(underruns) + 1)
        } else {
            copy(from: r, count: frames, left: left, right: right)
            copied = frames
        }
        sc_atomic_i64_store(readPosition, Int64(r + copied))

        // Level: RMS of both channels over the whole block.
        var sum: Float = 0
        var i = 0
        while i < frames {
            sum += left[i] * left[i] + right[i] * right[i]
            i += 1
        }
        storeLevel((sum / Float(frames * 2)).squareRoot())
    }

    /// Drops everything buffered without touching the write position, so a concurrent `write`
    /// stays correct. Consumer side: call it while the engine is stopped.
    public func discardBuffered() {
        sc_atomic_i64_store(readPosition, sc_atomic_i64_load(writePosition))
        sc_atomic_i64_store(primed, 0)
        storeLevel(0)
    }

    /// Back to a fresh ring for a new stream: positions, priming, level, and the underrun and
    /// dropped-frame counts.
    /// Only legal once the producer is cancelled and the engine is stopped.
    public func reset() {
        sc_atomic_i64_store(writePosition, 0)
        sc_atomic_i64_store(readPosition, 0)
        sc_atomic_i64_store(primed, 0)
        sc_atomic_i64_store(underruns, 0)
        sc_atomic_i64_store(dropped, 0)
        storeLevel(0)
    }

    // MARK: Readable from any thread

    public var fillFrames: Int {
        // Load read before write so steady SPSC reads do not underflow; clamp because a torn
        // snapshot across preemption can exceed capacityFrames or race with reset().
        let r = sc_atomic_i64_load(readPosition)
        let w = sc_atomic_i64_load(writePosition)
        return min(max(Int(w - r), 0), capacityFrames)
    }
    public var isPrimed: Bool { sc_atomic_i64_load(primed) != 0 }
    public var underrunCount: Int { Int(sc_atomic_i64_load(underruns)) }
    /// Frames `write` could not store because the ring was full, since the last `reset`.
    public var droppedFrames: Int { Int(sc_atomic_i64_load(dropped)) }
    /// RMS of the last rendered block, 0...1.
    public var level: Float { Float(bitPattern: UInt32(truncatingIfNeeded: sc_atomic_i64_load(levelBits))) }

    // MARK: Private

    @inline(__always)
    private func copy(from position: Int, count: Int, left: UnsafeMutablePointer<Float>,
                      right: UnsafeMutablePointer<Float>) {
        var done = 0
        while done < count {
            let slot = (position + done) % capacityFrames
            let run = min(count - done, capacityFrames - slot)
            let src = storage + slot * 2
            var i = 0
            while i < run {
                left[done + i] = src[2 * i]
                right[done + i] = src[2 * i + 1]
                i += 1
            }
            done += run
        }
    }

    @inline(__always)
    private func zero(_ ptr: UnsafeMutablePointer<Float>, count: Int) {
        var i = 0
        while i < count {
            ptr[i] = 0
            i += 1
        }
    }

    @inline(__always)
    private func storeLevel(_ value: Float) {
        sc_atomic_i64_store(levelBits, Int64(value.bitPattern))
    }

    private static func makeAtomic() -> OpaquePointer {
        guard let handle = sc_atomic_i64_create(0) else { fatalError("sc_atomic_i64_create failed") }
        return handle
    }
}
