import Foundation

/// What one metadata item means to the app. See the spec's metadata table.
public enum MetadataEvent: Equatable, Sendable {
    case sessionBegan, sessionEnded, paused
    /// `prsm` or `pffr`.
    case resumed
    /// `mdst` and `mden`. Their rtptime is ignored: iOS stamps it with the live RTP clock.
    case trackBatchBegan, trackBatchEnded
    /// Never empty: an item with no data or empty data decodes to nil instead.
    case title(String), artist(String), album(String), deviceName(String)
    /// `ssnc/daid`, the DACP-ID. It stays the same across reconnects from one app.
    case senderID(String)
    /// JPEG or PNG data, or nil when the item has length 0 (no art).
    case artwork(Data?)
    case progress(PlaybackProgress), volume(SenderVolume)
}

public struct PlaybackProgress: Equatable, Sendable {
    public let elapsed: TimeInterval
    public let duration: TimeInterval

    public init(elapsed: TimeInterval, duration: TimeInterval) {
        self.elapsed = elapsed
        self.duration = duration
    }
}

public struct SenderVolume: Equatable, Sendable {
    /// The sender's AirPlay volume: −30 to 0 dB, or −144 for mute.
    public let airplayDB: Double

    public init(airplayDB: Double) {
        self.airplayDB = airplayDB
    }

    public var isMuted: Bool { airplayDB <= -144 }

    /// 0 when muted, otherwise the −30...0 dB range mapped to 0...1.
    public var fraction: Double {
        isMuted ? 0 : min(1, max(0, (airplayDB + 30) / 30))
    }
}

public enum MetadataEventDecoder {
    /// RTP timestamps in `prgr` count frames at this rate.
    private static let rtpRate = 44_100.0

    private static let core = FourCC("core")
    private static let ssnc = FourCC("ssnc")

    public static func decode(_ item: MetadataItem) -> MetadataEvent? {
        switch (item.type, item.code) {
        case (core, FourCC("minm")): text(item).map(MetadataEvent.title)
        case (core, FourCC("asar")): text(item).map(MetadataEvent.artist)
        case (core, FourCC("asal")): text(item).map(MetadataEvent.album)
        case (ssnc, FourCC("snam")): text(item).map(MetadataEvent.deviceName)
        case (ssnc, FourCC("daid")): text(item).map(MetadataEvent.senderID)
        case (ssnc, FourCC("pbeg")): .sessionBegan
        case (ssnc, FourCC("pend")): .sessionEnded
        case (ssnc, FourCC("pfls")): .paused
        case (ssnc, FourCC("prsm")), (ssnc, FourCC("pffr")): .resumed
        case (ssnc, FourCC("mdst")): .trackBatchBegan
        case (ssnc, FourCC("mden")): .trackBatchEnded
        case (ssnc, FourCC("PICT")): artwork(item.data)
        case (ssnc, FourCC("prgr")): progress(item.data).map(MetadataEvent.progress)
        case (ssnc, FourCC("pvol")): volume(item.data).map(MetadataEvent.volume)
        default: nil
        }
    }

    private static func text(_ item: MetadataItem) -> String? {
        guard let data = item.data, !data.isEmpty else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Length 0 clears the art. Anything that is not JPEG or PNG is not an event.
    /// Trailing padding is left in place: ImageIO decodes the padded data unchanged.
    private static func artwork(_ data: Data?) -> MetadataEvent? {
        guard let data, !data.isEmpty else { return .artwork(nil) }
        let jpeg: [UInt8] = [0xFF, 0xD8, 0xFF]
        let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47]
        guard data.starts(with: jpeg) || data.starts(with: png) else { return nil }
        return .artwork(data)
    }

    /// `start/current/end` as 32-bit RTP times. Differences are taken modulo 2^32, so a clock that
    /// wraps between `start` and `current` still gives the right result.
    private static func progress(_ data: Data?) -> PlaybackProgress? {
        guard let data else { return nil }
        // Every field must parse: a corrupt field rejects the item instead of shifting the rest.
        let fields = String(decoding: data, as: UTF8.self).split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count == 3,
              let start = UInt32(fields[0]), let current = UInt32(fields[1]), let end = UInt32(fields[2])
        else { return nil }
        let elapsed = max(0, Int32(bitPattern: current &- start))
        let duration = max(0, Int32(bitPattern: end &- start))
        return PlaybackProgress(elapsed: Double(elapsed) / rtpRate, duration: Double(duration) / rtpRate)
    }

    /// `airplay,volume,lowest,highest`; only the first field is used.
    private static func volume(_ data: Data?) -> SenderVolume? {
        guard let data,
              let first = String(decoding: data, as: UTF8.self).split(separator: ",").first,
              let airplayDB = Double(first), airplayDB.isFinite   // NaN would break Equatable
        else { return nil }
        return SenderVolume(airplayDB: airplayDB)
    }
}
