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

/// What the built-in AirPlay Receiver means for our child.
public enum ReceiverState: Equatable, Sendable {
    case off
    case on
    /// The setting is off, but Control Center still listens on TCP 7000. macOS 27.3 keeps the
    /// port after the receiver is turned off, until Control Center restarts (measured 12-05), so
    /// our child would fail to bind it and restart in a loop.
    case holdingPort
}

public enum ReceiverStatus {
    /// The current key wins over the legacy misspelled key. An "on" key is enough. Otherwise
    /// the port decides: Control Center listening on TCP 7000 means the receiver still holds it
    /// after an "off" key, and means "on" when both keys are missing.
    public static func state(currentKey: Bool?,
                             legacyKey: Bool?,
                             controlCenterHoldsPort: () -> Bool) -> ReceiverState {
        let key = currentKey ?? legacyKey
        if key == true { return .on }
        guard controlCenterHoldsPort() else { return .off }
        return key == nil ? .on : .holdingPort
    }
}

public enum SpeakerProblem: Equatable, Sendable {
    case notInstalled
    case builtInReceiverOn
    case builtInReceiverHoldsPort
    case otherInstance(pids: [Int32])
    case gaveUp(log: [String])
}

public struct PreflightInputs: Sendable {
    public var binaryPath: String?
    public var receiver: ReceiverState
    public var foreignPIDs: [Int32]

    public init(binaryPath: String?, receiver: ReceiverState, foreignPIDs: [Int32]) {
        self.binaryPath = binaryPath
        self.receiver = receiver
        self.foreignPIDs = foreignPIDs
    }
}

public enum Preflight {
    /// The design spec's order: binary, built-in receiver, other instance.
    /// `.gaveUp` comes from the restart path, not from preflight.
    public static func firstProblem(_ inputs: PreflightInputs) -> SpeakerProblem? {
        if inputs.binaryPath == nil { return .notInstalled }
        switch inputs.receiver {
        case .on: return .builtInReceiverOn
        case .holdingPort: return .builtInReceiverHoldsPort
        case .off: break
        }
        if !inputs.foreignPIDs.isEmpty { return .otherInstance(pids: inputs.foreignPIDs) }
        return nil
    }
}
