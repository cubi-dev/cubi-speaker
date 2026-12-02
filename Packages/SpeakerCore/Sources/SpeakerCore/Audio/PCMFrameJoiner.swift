import Foundation

/// The PCM layout Shairport Sync writes to stdout with the rendered config.
public enum PCMFormat {
    public static let sampleRate = 44_100.0
    public static let channels = 2
    public static let bytesPerFrame = 4
}

/// Converts one S16 sample to Float32: -32 768 becomes -1.0 and 32 767 becomes 32 767 / 32 768.
@inline(__always)
public func floatSample(_ s: Int16) -> Float { Float(s) / 32_768 }

/// Turns stdout chunks into interleaved Int16 samples. A read can end mid-frame, so the joiner
/// keeps the 1 to 3 leftover bytes and puts them in front of the next chunk.
public struct PCMFrameJoiner: Sendable {
    private var leftover: [UInt8] = []

    public init() {}

    /// Interleaved L, R samples from every whole frame available; always an even count.
    public mutating func samples(from chunk: Data) -> [Int16] {
        let frames = (leftover.count + chunk.count) / PCMFormat.bytesPerFrame
        guard frames > 0 else {
            leftover.append(contentsOf: chunk)
            return []
        }
        var out = [Int16]()
        out.reserveCapacity(frames * PCMFormat.channels)
        // `raw` starts at the chunk's first byte, whatever the Data slice's startIndex is.
        chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var offset = 0
            if !leftover.isEmpty {
                // Complete the split frame from the front of this chunk without extra heap churn.
                let need = PCMFormat.bytesPerFrame - leftover.count
                leftover.append(contentsOf: raw.prefix(need))
                out.append(Self.sample(leftover[0], leftover[1]))
                out.append(Self.sample(leftover[2], leftover[3]))
                leftover.removeAll(keepingCapacity: true)
                offset = need
            }
            let whole = (raw.count - offset) / PCMFormat.bytesPerFrame * PCMFormat.bytesPerFrame
            var i = offset
            let end = offset + whole
            while i < end {
                out.append(Self.sample(raw[i], raw[i + 1]))
                i += 2
            }
            if end < raw.count {
                leftover.append(contentsOf: raw[end...])
            }
        }
        return out
    }

    /// Drops any partial frame, for example when a new child's stream starts.
    public mutating func reset() { leftover.removeAll(keepingCapacity: true) }

    @inline(__always)
    private static func sample(_ lo: UInt8, _ hi: UInt8) -> Int16 {
        Int16(bitPattern: UInt16(lo) | UInt16(hi) << 8)
    }
}
