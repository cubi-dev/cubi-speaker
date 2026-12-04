import Foundation
import Testing
@testable import SpeakerCore

private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
private let artX = Data([0xFF, 0xD8, 0xFF, 0x01])
private let artY = Data([0xFF, 0xD8, 0xFF, 0x02])
private let progP = PlaybackProgress(elapsed: 1, duration: 200)
private let progQ = PlaybackProgress(elapsed: 2, duration: 300)

/// One `mdst`..`mden` batch.
private func batch(_ title: String?, artist: String? = nil, album: String? = nil) -> [MetadataEvent] {
    [.trackBatchBegan] + [title.map(MetadataEvent.title), artist.map(MetadataEvent.artist),
                          album.map(MetadataEvent.album)].compactMap { $0 } + [.trackBatchEnded]
}

private func state(_ events: [MetadataEvent]) -> NowPlaying {
    var n = NowPlaying()
    for e in events { n.apply(e, at: t0) }
    return n
}

@Test func pictureBeforeFirstBatch() {
    let n = state([.sessionBegan, .artwork(artX)] + batch("A"))
    #expect(n.artwork == artX)
    #expect(n.title == "A")
}

@Test func pictureAfterBatch() {
    #expect(state(batch("A") + [.artwork(artX)]).artwork == artX)
}

@Test func sameTitleKeepsArtwork() {
    let n = state([.artwork(artX), .progress(progP)] + batch("A") + batch("A"))
    #expect(n.artwork == artX)
    #expect(n.progress == progP)
}

@Test func trackChangeClearsStaleArtwork() {
    let n = state([.artwork(artX), .progress(progP)] + batch("A") + batch("B"))
    #expect(n.title == "B")
    #expect(n.artwork == nil)
    #expect(n.progress == nil)
}

@Test func pictureJustBeforeNewTrackKept() {
    #expect(state([.artwork(artX)] + batch("A") + [.artwork(artY)] + batch("B")).artwork == artY)
}

@Test func progressJustBeforeNewTrackKept() {
    #expect(state([.progress(progP)] + batch("A") + [.progress(progQ)] + batch("B")).progress == progQ)
}

@Test func emptyPictureClears() {
    #expect(state(batch("A") + [.artwork(artX), .artwork(nil)]).artwork == nil)
}

@Test func newTrackClearsStaleArtist() {
    let n = state(batch("A", artist: "Old", album: "L") + batch("B"))
    #expect(n.title == "B")
    #expect(n.artist == nil)
    #expect(n.album == nil)
}

@Test func textOutsideBatchIgnored() {
    let n = state([.title("A"), .artist("X"), .album("L")])
    #expect(n.title == nil)
    #expect(n.artist == nil)
    #expect(n.album == nil)
}

@Test(.enabled(if: RealCapture.isAvailable)) func replaysRealCapture() throws {
    let file = try Data(contentsOf: RealCapture.musicURL)
    var parser = MetadataStreamParser()
    var n = NowPlaying()
    var batches = 0
    var batchesWithArt = 0
    var now = t0
    var offset = 0
    while offset < file.count {
        let end = min(offset + 65_536, file.count)
        for item in parser.feed(file.subdata(in: offset..<end)) {
            guard let event = MetadataEventDecoder.decode(item) else { continue }
            now += 0.01
            n.apply(event, at: now)
            if event == .trackBatchEnded {
                batches += 1
                if n.artwork != nil { batchesWithArt += 1 }
            }
        }
        offset = end
    }
    #expect(batches == 50)
    #expect(batchesWithArt >= 30, "artwork on \(batchesWithArt) of \(batches) batches")
    #expect(!n.isPaused)
}

@Test func replaysCaptureShape() {
    var n = NowPlaying()
    for e: MetadataEvent in [.sessionBegan, .resumed, .paused, .resumed, .artwork(artX)] { n.apply(e, at: t0) }
    for e in batch("A") { n.apply(e, at: t0) }
    #expect(n.artwork == artX)
    for e in batch("A") + batch("B") { n.apply(e, at: t0) }
    #expect(n.title == "B")
    #expect(n.artwork == nil)
    for e in [MetadataEvent.artwork(nil), .artwork(artY)] + batch("B") { n.apply(e, at: t0) }
    #expect(n.artwork == artY)
    #expect(!n.isPaused)
}

@Test func firstFrameClearsPause() {
    #expect(!state([.sessionBegan, .resumed, .paused, .resumed]).isPaused)
}

@Test func pauseWithPayloadPauses() {
    #expect(state([.sessionBegan, .paused]).isPaused)
    #expect(!state([.sessionBegan, .paused, .resumed]).isPaused)
}

@Test func sessionEndResets() {
    let n = state([.deviceName("Phone"), .sessionBegan, .artwork(artX), .progress(progP),
                   .volume(SenderVolume(airplayDB: -10)), .paused] + batch("A", artist: "B", album: "C")
                  + [.trackBatchBegan, .title("half"), .sessionEnded])
    #expect(n == NowPlaying())
}

@Test func deviceNameSurvivesSessionBegan() {
    let n = state([.deviceName("Dung's iPhone"), .sessionBegan])
    #expect(n.deviceName == "Dung's iPhone")
    #expect(n.isActive)
}

@Test func elapsedAdvancesAndFreezes() {
    var n = NowPlaying()
    n.apply(.sessionBegan, at: t0)
    n.apply(.progress(PlaybackProgress(elapsed: 10, duration: 100)), at: t0)
    #expect(n.elapsed(at: t0 + 5) == 15)
    n.apply(.paused, at: t0 + 5)
    #expect(n.elapsed(at: t0 + 50) == 15)
    n.apply(.resumed, at: t0 + 50)
    #expect(n.elapsed(at: t0 + 60) == 25)
    #expect(n.elapsed(at: t0 + 200) == 100)
}

@Test func elapsedIsNilWithoutProgress() {
    #expect(state([.sessionBegan]).elapsed(at: t0) == nil)
}

@Test func takeoverClearsTrackAndSwitchesDevice() {
    var n = state([.deviceName("A"), .sessionBegan] + batch("Song") + [.artwork(artX), .sessionEnded])
    for e: MetadataEvent in [.deviceName("B"), .sessionBegan] { n.apply(e, at: t0) }
    #expect(n.deviceName == "B")
    #expect(n.title == nil)
    #expect(n.artwork == nil)
    #expect(n.isActive)
}

@Test func untitledBatchAfterTitledTrackIsTrackChange() {
    let n = state([.artwork(artX), .progress(progP)] + batch("A") + batch(nil))
    #expect(n.title == nil)
    #expect(n.artwork == nil)
    #expect(n.progress == nil)
}

@Test func sameTitleClearsMissingArtistAndAlbum() {
    let n = state(batch("A", artist: "Old", album: "L") + batch("A"))
    #expect(n.title == "A")
    #expect(n.artist == nil)
    #expect(n.album == nil)
}

@Test func progressWhilePausedWaitsForResume() {
    var n = NowPlaying()
    n.apply(.sessionBegan, at: t0)
    n.apply(.paused, at: t0)
    n.apply(.progress(PlaybackProgress(elapsed: 10, duration: 100)), at: t0)
    #expect(n.elapsed(at: t0 + 20) == 10)
    n.apply(.resumed, at: t0 + 20)
    #expect(n.elapsed(at: t0 + 30) == 20)
}

@Test func secondResumeKeepsTheClock() {
    // prsm then pffr while already playing must not restart the clock.
    var n = NowPlaying()
    n.apply(.progress(PlaybackProgress(elapsed: 10, duration: 100)), at: t0)
    n.apply(.resumed, at: t0 + 5)
    #expect(n.elapsed(at: t0 + 10) == 20)
}

@Test func resumeWithoutProgressLeavesElapsedNil() {
    #expect(state([.sessionBegan, .paused, .resumed]).elapsed(at: t0 + 10) == nil)
}

@Test func displayIgnoresPrivateBookkeeping() {
    let closed = state(batch("Song", artist: "Artist", album: "Album"))
    var open = closed
    open.apply(.trackBatchBegan, at: t0)
    open.apply(.title("Next"), at: t0)
    #expect(open != closed)
    #expect(open.display == closed.display)
}
