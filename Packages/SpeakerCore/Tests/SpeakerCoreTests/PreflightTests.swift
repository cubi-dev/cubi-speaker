import Foundation
import Testing
@testable import SpeakerCore

private func inputs(binaryPath: String? = "/opt/homebrew/bin/shairport-sync",
                    receiver: ReceiverState = .off,
                    foreignPIDs: [Int32] = []) -> PreflightInputs {
    PreflightInputs(binaryPath: binaryPath, receiver: receiver, foreignPIDs: foreignPIDs)
}

@Test func locatorOrder() {
    let candidates = BinaryLocator.candidates
    #expect(candidates == ["/opt/homebrew/bin/shairport-sync", "/usr/local/bin/shairport-sync"])

    // An executable override wins over every candidate.
    #expect(BinaryLocator.locate(override: "/custom/shairport-sync") { $0 == "/custom/shairport-sync" }
        == "/custom/shairport-sync")
    // A non-executable override falls through to the first executable candidate.
    #expect(BinaryLocator.locate(override: "/missing/shairport-sync") { $0 == candidates[1] } == candidates[1])
    // An empty override counts as no override.
    #expect(BinaryLocator.locate(override: "") { $0 == candidates[0] } == candidates[0])
    // The first executable candidate wins.
    #expect(BinaryLocator.locate(override: nil) { _ in true } == candidates[0])
    // No executable candidate at all gives nil.
    #expect(BinaryLocator.locate(override: nil) { _ in false } == nil)
    #expect(BinaryLocator.locate(override: "/missing/shairport-sync") { _ in false } == nil)
}

@Test func receiverKeys() {
    var probes = 0
    func holds() -> Bool {
        probes += 1
        return true
    }
    func free() -> Bool {
        probes += 1
        return false
    }

    // An "on" key wins and never probes.
    #expect(ReceiverStatus.state(currentKey: true, legacyKey: nil, controlCenterHoldsPort: holds) == .on)
    #expect(ReceiverStatus.state(currentKey: true, legacyKey: false, controlCenterHoldsPort: holds) == .on)
    #expect(ReceiverStatus.state(currentKey: nil, legacyKey: true, controlCenterHoldsPort: holds) == .on)
    #expect(probes == 0)

    // The current key wins over the legacy key.
    #expect(ReceiverStatus.state(currentKey: false, legacyKey: true, controlCenterHoldsPort: free) == .off)
    #expect(probes == 1)

    // An "off" key with the port still held by Control Center: macOS 27.3 keeps listening on
    // TCP 7000 after the receiver is turned off, until Control Center restarts (measured 12-05).
    #expect(ReceiverStatus.state(currentKey: false, legacyKey: nil, controlCenterHoldsPort: holds) == .holdingPort)
    #expect(ReceiverStatus.state(currentKey: nil, legacyKey: false, controlCenterHoldsPort: holds) == .holdingPort)
    #expect(probes == 3)
    #expect(ReceiverStatus.state(currentKey: false, legacyKey: nil, controlCenterHoldsPort: free) == .off)
    #expect(ReceiverStatus.state(currentKey: nil, legacyKey: false, controlCenterHoldsPort: free) == .off)
    #expect(probes == 5)

    // Both keys missing: the port decides.
    #expect(ReceiverStatus.state(currentKey: nil, legacyKey: nil, controlCenterHoldsPort: holds) == .on)
    #expect(ReceiverStatus.state(currentKey: nil, legacyKey: nil, controlCenterHoldsPort: free) == .off)
    #expect(probes == 7)
}

@Test func preflightOrder() {
    // Binary first: it wins over the receiver and other instances.
    #expect(Preflight.firstProblem(inputs(binaryPath: nil, receiver: .on, foreignPIDs: [42])) == .notInstalled)
    #expect(Preflight.firstProblem(inputs(binaryPath: nil, receiver: .holdingPort)) == .notInstalled)
    #expect(Preflight.firstProblem(inputs(binaryPath: nil)) == .notInstalled)
    // Receiver second: it wins over other instances.
    #expect(Preflight.firstProblem(inputs(receiver: .on, foreignPIDs: [42])) == .builtInReceiverOn)
    #expect(Preflight.firstProblem(inputs(receiver: .holdingPort, foreignPIDs: [42]))
        == .builtInReceiverHoldsPort)
    #expect(Preflight.firstProblem(inputs(receiver: .holdingPort)) == .builtInReceiverHoldsPort)
    // Other instance third.
    #expect(Preflight.firstProblem(inputs(foreignPIDs: [42])) == .otherInstance(pids: [42]))
    #expect(Preflight.firstProblem(inputs(foreignPIDs: [42, 43])) == .otherInstance(pids: [42, 43]))
    // Clear.
    #expect(Preflight.firstProblem(inputs()) == nil)
    #expect(Preflight.firstProblem(inputs(binaryPath: "/usr/local/bin/shairport-sync")) == nil)
}
