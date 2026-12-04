import Foundation

public struct RestartPolicy: Equatable, Sendable {
    private var attempt = 0

    public init() {}

    /// 1, 2, 4, 8, 16 seconds, then nil. nil keeps coming until `markHealthy`.
    public mutating func nextDelay() -> TimeInterval? {
        guard attempt < 5 else { return nil }
        let delay = TimeInterval(1 << attempt)
        attempt += 1
        return delay
    }

    /// A child that ran 60 s healthy resets the backoff.
    public mutating func markHealthy() {
        attempt = 0
    }
}
