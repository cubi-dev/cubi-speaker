import Testing
@testable import SpeakerCore

@Test func backoff() {
    var policy = RestartPolicy()
    #expect(policy.nextDelay() == 1)
    #expect(policy.nextDelay() == 2)
    #expect(policy.nextDelay() == 4)
    #expect(policy.nextDelay() == 8)
    #expect(policy.nextDelay() == 16)
    #expect(policy.nextDelay() == nil)
    #expect(policy.nextDelay() == nil)

    policy.markHealthy()
    #expect(policy.nextDelay() == 1)
    #expect(policy.nextDelay() == 2)

    // markHealthy resets from anywhere in the sequence.
    var partial = RestartPolicy()
    _ = partial.nextDelay()
    _ = partial.nextDelay()
    partial.markHealthy()
    #expect(partial.nextDelay() == 1)
}
