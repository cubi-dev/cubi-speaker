/// Splits `AudioRingBuffer.underrunCount` into underruns inside a stream and underruns at its edges.
///
/// The ring counts an underrun whenever it runs dry while primed. That also happens at the edges
/// of every input session: the final drain after Shairport Sync stops writing, and the silence
/// lead-in that the stdout backend writes all at once on resume. Only underruns between the first
/// and the last audible block of a session are stream underruns.
public struct UnderrunTally: Sendable {
    /// Stream underruns from sessions that have ended.
    private var closedSessions = 0
    /// Ring total at the first audible block of the current session; nil until one is heard.
    private var sessionBaseline: Int?
    /// Ring total at the latest audible block of the current session.
    private var lastAudible = 0
    private var total = 0

    public init() {}

    /// Feeds one sample of the ring's underrun total and whether the block was audible.
    public mutating func observe(totalUnderruns: Int, audible: Bool) {
        total = totalUnderruns
        guard audible else { return }
        if sessionBaseline == nil { sessionBaseline = totalUnderruns }
        lastAudible = totalUnderruns
    }

    /// The input went quiet. Underruns after the last audible block belong to the boundary.
    public mutating func inputStopped() {
        closedSessions = streamUnderruns
        sessionBaseline = nil
    }

    /// Underruns between audible blocks of the same session.
    public var streamUnderruns: Int {
        closedSessions + (sessionBaseline.map { lastAudible - $0 } ?? 0)
    }

    /// Underruns at session edges: lead-in before the first audible block, drain after the last.
    public var boundaryUnderruns: Int { total - streamUnderruns }
}
