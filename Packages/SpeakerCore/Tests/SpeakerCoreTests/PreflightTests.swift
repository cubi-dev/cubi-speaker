import Foundation
import Testing
@testable import SpeakerCore

private func inputs(binaryPath: String? = "/opt/homebrew/bin/shairport-sync",
                    receiverOn: Bool = false,
                    foreignPIDs: [Int32] = []) -> PreflightInputs {
    PreflightInputs(binaryPath: binaryPath, receiverOn: receiverOn, foreignPIDs: foreignPIDs)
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
    func probe() -> Bool {
        probes += 1
        return true
    }

    // The current key wins and never probes.
    #expect(ReceiverStatus.isOn(currentKey: true, legacyKey: nil, probe: probe))
    #expect(probes == 0)
    #expect(ReceiverStatus.isOn(currentKey: true, legacyKey: false, probe: probe))
    #expect(probes == 0)
    #expect(!ReceiverStatus.isOn(currentKey: false, legacyKey: true, probe: probe))
    #expect(probes == 0)

    // The legacy key is used only when the current key is missing.
    #expect(ReceiverStatus.isOn(currentKey: nil, legacyKey: true, probe: probe))
    #expect(probes == 0)
    #expect(!ReceiverStatus.isOn(currentKey: nil, legacyKey: false, probe: probe))
    #expect(probes == 0)

    // Both keys missing: the probe decides.
    #expect(ReceiverStatus.isOn(currentKey: nil, legacyKey: nil, probe: probe))
    #expect(probes == 1)
    #expect(!ReceiverStatus.isOn(currentKey: nil, legacyKey: nil) {
        probes += 1
        return false
    })
    #expect(probes == 2)
}

@Test func preflightOrder() {
    // Binary first: it wins over the receiver and other instances.
    #expect(Preflight.firstProblem(inputs(binaryPath: nil, receiverOn: true, foreignPIDs: [42])) == .notInstalled)
    #expect(Preflight.firstProblem(inputs(binaryPath: nil)) == .notInstalled)
    // Receiver second: it wins over other instances.
    #expect(Preflight.firstProblem(inputs(receiverOn: true, foreignPIDs: [42])) == .builtInReceiverOn)
    // Other instance third.
    #expect(Preflight.firstProblem(inputs(foreignPIDs: [42])) == .otherInstance(pids: [42]))
    #expect(Preflight.firstProblem(inputs(foreignPIDs: [42, 43])) == .otherInstance(pids: [42, 43]))
    // Clear.
    #expect(Preflight.firstProblem(inputs()) == nil)
    #expect(Preflight.firstProblem(inputs(binaryPath: "/usr/local/bin/shairport-sync")) == nil)
}
