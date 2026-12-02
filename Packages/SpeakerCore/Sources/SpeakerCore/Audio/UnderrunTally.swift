/// Splits `AudioRingBuffer.underrunCount` into underruns inside a stream and underruns at its edges.
///
/// The ring counts an underrun whenever it runs dry while primed. That also happens at the edges
/// of every input session: the final drain after Shairport Sync stops writing, and the silence
/// lead-in that the stdout backend writes all at once on resume. Only underruns between the first
/// and the last audible block of a session are stream underruns.
///
/// Limit: a session ends only when the reader reports 2 s of quiet, so a pause shorter than that
/// counts its drain and lead-in as stream underruns.
public struct UnderrunTally: Sendable {
    /// Stream underruns from sessions that have ended.
    private var closedSessions = 0
    /// Ring total at the first audible block of the current session; nil until one is heard.
    private var sessionBaseline: Int?
    /// Ring total at the latest audible block of the current session.
    private var lastAudible = 0
    private var total = 0

    public init() {}

    /// RMS above this counts as audible.
    public static let audibleLevel: Float = 0.001

    /// Feeds one sample of the ring. Load `underrunCount` first, then `isPrimed`, then `level`:
    /// the ring clears `primed` before it bumps the count, so a sample that sees a new underrun
    /// also sees `primed == false`. The drain block at a pause still carries real audio, so it is
    /// audible only while primed.
    public mutating func observe(totalUnderruns: Int, isPrimed: Bool, level: Float) {
        observe(totalUnderruns: totalUnderruns, audible: isPrimed && level > Self.audibleLevel)
    }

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
