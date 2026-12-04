import Foundation

/// What is playing now, built from metadata events. See the spec's "Rules the reducer follows".
///
/// `==` also compares the private bookkeeping (the open batch, the since-`mden` flags, the
/// elapsed clock), so two values can differ while every public field is the same. UI code
/// should compare `display`, not whole `NowPlaying` values.
public struct NowPlaying: Equatable, Sendable {
    public private(set) var isActive = false
    public private(set) var isPaused = false
    public private(set) var title: String?
    public private(set) var artist: String?
    public private(set) var album: String?
    /// Survives `sessionBegan`, because Classic AirPlay sends `snam` before `pbeg`.
    public private(set) var deviceName: String?
    /// The last `PICT`. Cleared on a track change when no `PICT` arrived since the previous `mden`.
    public private(set) var artwork: Data?
    public private(set) var progress: PlaybackProgress?
    public private(set) var volume: SenderVolume?

    /// The fields the UI shows, without the reducer's private bookkeeping.
    public struct DisplayState: Equatable, Sendable {
        public let isActive: Bool
        public let isPaused: Bool
        public let title: String?
        public let artist: String?
        public let album: String?
        public let deviceName: String?
        public let artwork: Data?
        public let progress: PlaybackProgress?
        public let volume: SenderVolume?
    }

    public var display: DisplayState {
        DisplayState(isActive: isActive, isPaused: isPaused, title: title, artist: artist,
                     album: album, deviceName: deviceName, artwork: artwork,
                     progress: progress, volume: volume)
    }

    /// Track text collects here between `mdst` and `mden`; nil outside a batch.
    private var batch: TrackBatch?
    private var pictureSinceBatch = false
    private var progressSinceBatch = false
    /// Elapsed seconds at `playingSince`, or the frozen value while paused.
    private var elapsedBase: TimeInterval = 0
    /// When elapsed time last started counting; nil while paused or without progress.
    private var playingSince: Date?

    private struct TrackBatch: Equatable, Sendable {
        var title: String?
        var artist: String?
        var album: String?
    }

    public init() {}

    public mutating func apply(_ event: MetadataEvent, at now: Date) {
        switch event {
        case .sessionBegan:
            isActive = true
        case .sessionEnded:
            self = NowPlaying()
        case .paused:
            if let playingSince {
                elapsedBase += now.timeIntervalSince(playingSince)
                self.playingSince = nil
            }
            isPaused = true
        case .resumed:
            if progress != nil, playingSince == nil {
                playingSince = now
            }
            isPaused = false
        case .trackBatchBegan:
            batch = TrackBatch()
        case .trackBatchEnded:
            endBatch()
        case .title(let text):
            batch?.title = text
        case .artist(let text):
            batch?.artist = text
        case .album(let text):
            batch?.album = text
        case .deviceName(let name):
            deviceName = name
        case .senderID:
            break
        case .artwork(let data):
            artwork = data
            pictureSinceBatch = true
        case .progress(let value):
            progress = value
            elapsedBase = value.elapsed
            playingSince = isPaused ? nil : now
            progressSinceBatch = true
        case .volume(let value):
            volume = value
        }
    }

    /// Grows while playing, freezes while paused, and never goes above the duration.
    public func elapsed(at now: Date) -> TimeInterval? {
        guard let progress else { return nil }
        let running = playingSince.map { now.timeIntervalSince($0) } ?? 0
        return min(max(0, progress.duration), max(0, elapsedBase + running))
    }

    private mutating func endBatch() {
        guard let batch else { return }
        let isTrackChange = title != nil && batch.title != title
        if isTrackChange {
            if !pictureSinceBatch { artwork = nil }
            if !progressSinceBatch { clearProgress() }
        }
        title = batch.title
        artist = batch.artist
        album = batch.album
        self.batch = nil
        pictureSinceBatch = false
        progressSinceBatch = false
    }

    private mutating func clearProgress() {
        progress = nil
        elapsedBase = 0
        playingSince = nil
    }
}
