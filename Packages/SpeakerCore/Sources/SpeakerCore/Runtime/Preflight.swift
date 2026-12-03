import Foundation

public enum BinaryLocator {
    public static let candidates = [
        "/opt/homebrew/bin/shairport-sync",
        "/usr/local/bin/shairport-sync",
    ]

    /// An executable override wins. An empty or non-executable override falls
    /// through to the Homebrew candidates in order.
    public static func locate(override: String?, isExecutable: (String) -> Bool) -> String? {
        if let override, !override.isEmpty, isExecutable(override) { return override }
        return candidates.first(where: isExecutable)
    }
}

public enum ReceiverStatus {
    /// The current key wins over the legacy misspelled key. The TCP probe runs
    /// only when both keys are missing.
    public static func isOn(currentKey: Bool?, legacyKey: Bool?, probe: () -> Bool) -> Bool {
        if let currentKey { return currentKey }
        if let legacyKey { return legacyKey }
        return probe()
    }
}

public enum SpeakerProblem: Equatable, Sendable {
    case notInstalled
    case builtInReceiverOn
    case otherInstance(pids: [Int32])
    case gaveUp(log: [String])
}

public struct PreflightInputs: Sendable {
    public var binaryPath: String?
    public var receiverOn: Bool
    public var foreignPIDs: [Int32]

    public init(binaryPath: String?, receiverOn: Bool, foreignPIDs: [Int32]) {
        self.binaryPath = binaryPath
        self.receiverOn = receiverOn
        self.foreignPIDs = foreignPIDs
    }
}

public enum Preflight {
    /// The design spec's order: binary, built-in receiver, other instance.
    /// `.gaveUp` comes from the restart path, not from preflight.
    public static func firstProblem(_ inputs: PreflightInputs) -> SpeakerProblem? {
        if inputs.binaryPath == nil { return .notInstalled }
        if inputs.receiverOn { return .builtInReceiverOn }
        if !inputs.foreignPIDs.isEmpty { return .otherInstance(pids: inputs.foreignPIDs) }
        return nil
    }
}
