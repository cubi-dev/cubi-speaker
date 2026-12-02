import Testing
@testable import SpeakerCore

// Round 3 review C1: the ring counts an underrun when a stream stops (final drain) and when it
// resumes (the stdout backend's unthrottled silence lead-in). Only underruns between the first
// and last audible block of an input session are stream underruns.

@Test func steadyPlaybackHasNoUnderruns() {
    var t = UnderrunTally()
    t.observe(totalUnderruns: 0, audible: true)
    t.observe(totalUnderruns: 0, audible: true)
    #expect(t.streamUnderruns == 0); #expect(t.boundaryUnderruns == 0)
}

@Test func leadInBeforeFirstAudibleBlockIsBoundary() {
    var t = UnderrunTally()
    t.observe(totalUnderruns: 1, audible: false)
    t.observe(totalUnderruns: 1, audible: true)
    #expect(t.streamUnderruns == 0); #expect(t.boundaryUnderruns == 1)
}

@Test func finalDrainAfterLastAudibleBlockIsBoundary() {
    var t = UnderrunTally()
    t.observe(totalUnderruns: 0, audible: true)
    t.observe(totalUnderruns: 1, audible: false)
    #expect(t.streamUnderruns == 0); #expect(t.boundaryUnderruns == 1)
    t.inputStopped()
    #expect(t.streamUnderruns == 0); #expect(t.boundaryUnderruns == 1)
}

@Test func underrunBetweenAudibleBlocksIsStream() {
    var t = UnderrunTally()
    t.observe(totalUnderruns: 0, audible: true)
    t.observe(totalUnderruns: 1, audible: false)
    t.observe(totalUnderruns: 1, audible: true)
    #expect(t.streamUnderruns == 1); #expect(t.boundaryUnderruns == 0)
}

@Test func pauseAndResumeKeepStreamCountAcrossSessions() {
    var t = UnderrunTally()
    t.observe(totalUnderruns: 0, audible: true)
    t.observe(totalUnderruns: 1, audible: true)    // real underrun mid-stream
    t.observe(totalUnderruns: 2, audible: false)   // drain at pause
    t.inputStopped()
    t.observe(totalUnderruns: 3, audible: false)   // lead-in on resume
    t.observe(totalUnderruns: 3, audible: true)
    t.observe(totalUnderruns: 4, audible: true)    // real underrun mid-stream
    #expect(t.streamUnderruns == 2); #expect(t.boundaryUnderruns == 2)
}

// Round 3c review R3c-1: the drain block at a pause still holds real audio (level > 0.001) while
// it bumps the underrun count and clears `primed`. Audible must also require `isPrimed`.
@Test func drainBlockWithAudibleTailIsBoundary() {
    var t = UnderrunTally()
    t.observe(totalUnderruns: 0, isPrimed: true, level: 0.2)
    t.observe(totalUnderruns: 1, isPrimed: false, level: 0.13)   // partial drain block
    t.inputStopped()
    #expect(t.streamUnderruns == 0); #expect(t.boundaryUnderruns == 1)
}

@Test func quietPrimedBlockIsNotAudible() {
    var t = UnderrunTally()
    t.observe(totalUnderruns: 1, isPrimed: true, level: 0.0005)  // lead-in silence while primed
    t.observe(totalUnderruns: 1, isPrimed: true, level: 0.2)
    #expect(t.streamUnderruns == 0); #expect(t.boundaryUnderruns == 1)
}
