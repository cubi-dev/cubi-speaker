import Foundation

public enum ChildPhase: Equatable, Sendable {
    case stopped
    case starting
    case running
    case stopping
    case waitingToRestart
    case gaveUp
}

public enum SpeakerEvent: Equatable, Sendable {
    case userTurnedOn
    case userTurnedOff
    case userRetried
    case preflightFinished(SpeakerProblem?)
    case childStarted
    case childExited(log: [String])
    case childHealthy // after 60 s running
    case childStartFailed(log: [String]) // ShairportProcess.start threw
    case restartTimerFired
    case settingsNeedRestart
    case sessionBegan
    case sessionEnded
    case deviceName(String)
    case notifyGraceFired
    case senderID(String)
    case senderForgetFired
}

public enum SpeakerEffect: Equatable, Sendable {
    case runPreflight
    case startChild
    case stopChild
    case scheduleRestart(after: TimeInterval)
    case cancelRestart
    case notifyDeviceStarted(String?) // nil when no snam came by the grace timer
    case scheduleNotifyGrace(after: TimeInterval)
    case cancelNotifyGrace
    case scheduleSenderForget(after: TimeInterval)
    case cancelSenderForget
}

public enum MenuBarIconState: Equatable, Sendable {
    case off
    case ready
    case playing
    case needsAttention
}

/// The pure reducer behind the app: what the user wants, kept apart from what
/// the child process is doing. It performs no I/O; every side effect comes back
/// as a `SpeakerEffect` in the order the caller must run it.
public struct SpeakerMachine: Equatable, Sendable {
    public private(set) var wantsOn: Bool
    public private(set) var phase: ChildPhase
    /// Always nil while `wantsOn` is false.
    public private(set) var displayedProblem: SpeakerProblem?
    /// A settings change waiting for the session to end.
    public private(set) var restartPending: Bool
    public private(set) var sessionActive: Bool

    private var policy = RestartPolicy()
    private var lastFailureLog: [String] = []
    /// An unexpected exit asked for a preflight; its clean result must schedule
    /// the backoff, not start the child at once.
    private var awaitingRestartPreflight = false
    /// Why the machine asked for the child to stop. An exit it asked for is not
    /// a crash.
    private var stopReason: StopReason?
    /// The latest `snam`, kept between sessions until a cleanup or a session end.
    private var storedDeviceName: String?
    /// The latest `daid`, kept between sessions until a cleanup or a session end.
    private var storedSenderID: String?
    /// The one sender whose next session stays quiet, with its 300 s timer.
    private var quietSenderID: String?
    private var notification: NotificationState = .none

    public init(wantsOn: Bool) {
        self.wantsOn = wantsOn
        self.phase = .stopped
        self.displayedProblem = nil
        self.restartPending = false
        self.sessionActive = false
    }

    public var icon: MenuBarIconState {
        if !wantsOn { return .off }
        if displayedProblem != nil { return .needsAttention }
        if phase == .running && sessionActive { return .playing }
        return .ready
    }

    public mutating func handle(_ event: SpeakerEvent) -> [SpeakerEffect] {
        switch event {
        case .userTurnedOn: return turnedOn()
        case .userTurnedOff: return turnedOff()
        case .userRetried: return retried()
        case .preflightFinished(let problem): return preflightFinished(problem)
        case .childStarted: return childStarted()
        case .childExited(let log): return childExited(log: log)
        case .childHealthy: return childHealthy()
        case .childStartFailed(let log): return childStartFailed(log: log)
        case .restartTimerFired: return restartTimerFired()
        case .settingsNeedRestart: return settingsNeedRestart()
        case .sessionBegan: return sessionBegan()
        case .sessionEnded: return sessionEnded()
        case .deviceName(let name): return deviceName(name)
        case .notifyGraceFired: return notifyGraceFired()
        case .senderID(let id): return senderID(id)
        case .senderForgetFired: return senderForgetFired()
        }
    }

    // MARK: - User intent

    private mutating func turnedOn() -> [SpeakerEffect] {
        guard !wantsOn else { return [] }
        wantsOn = true
        // A fresh start, like Retry: a backoff used up before the turn-off does not carry over.
        policy.markHealthy()
        return [.runPreflight]
    }

    private mutating func turnedOff() -> [SpeakerEffect] {
        guard wantsOn else { return [] }
        wantsOn = false
        displayedProblem = nil
        restartPending = false
        awaitingRestartPreflight = false
        var effects = cleanUpSession()
        switch phase {
        case .waitingToRestart:
            effects.append(.cancelRestart)
            phase = .stopped
            stopReason = nil
        case .running, .starting:
            phase = .stopping
            stopReason = .userOff
            effects.append(.stopChild)
        case .stopping:
            // The child is already on its way out; do not restart it afterwards.
            stopReason = .userOff
        case .stopped, .gaveUp:
            phase = .stopped
            stopReason = nil
        }
        return effects
    }

    private mutating func retried() -> [SpeakerEffect] {
        policy.markHealthy()
        displayedProblem = nil
        phase = .stopped
        awaitingRestartPreflight = false
        stopReason = nil
        return [.runPreflight]
    }

    // MARK: - Preflight and the child

    private mutating func preflightFinished(_ problem: SpeakerProblem?) -> [SpeakerEffect] {
        guard wantsOn else { return [] }
        if let problem { return blocked(by: problem) }
        switch phase {
        case .waitingToRestart, .gaveUp, .stopping, .starting, .running:
            // Opening the popover never clears the error card or skips the
            // backoff; a start already in flight is left alone.
            return []
        case .stopped:
            if awaitingRestartPreflight {
                awaitingRestartPreflight = false
                guard let delay = policy.nextDelay() else {
                    phase = .gaveUp
                    displayedProblem = .gaveUp(log: lastFailureLog)
                    return []
                }
                phase = .waitingToRestart
                return [.scheduleRestart(after: delay)]
            }
            displayedProblem = nil
            phase = .starting
            return [.startChild]
        }
    }

    private mutating func blocked(by problem: SpeakerProblem) -> [SpeakerEffect] {
        var effects = cleanUpSession()
        displayedProblem = problem
        restartPending = false
        awaitingRestartPreflight = false
        switch phase {
        case .running, .starting:
            phase = .stopping
            stopReason = .blocker
            effects.append(.stopChild)
        case .waitingToRestart:
            phase = .stopped
            stopReason = nil
            effects.append(.cancelRestart)
        case .stopping:
            // A settings restart is already stopping the child; do not restart.
            stopReason = .blocker
        case .stopped, .gaveUp:
            phase = .stopped
            stopReason = nil
        }
        return effects
    }

    private mutating func childStarted() -> [SpeakerEffect] {
        // A start that lands after a stop was requested is already being killed.
        guard stopReason == nil else { return [] }
        phase = .running
        awaitingRestartPreflight = false
        return []
    }

    private mutating func childExited(log: [String]) -> [SpeakerEffect] {
        let reason = stopReason
        stopReason = nil
        restartPending = false
        var effects = cleanUpSession()
        phase = .stopped
        switch reason {
        case .userOff?:
            // The exit the machine asked for. If the user turned the speaker
            // back on while it stopped, start it again.
            if wantsOn { effects.append(.runPreflight) }
        case .blocker?:
            break
        case .settingsRestart?:
            if wantsOn { effects.append(.runPreflight) }
        case nil:
            if wantsOn {
                lastFailureLog = log
                awaitingRestartPreflight = true
                effects.append(.runPreflight)
            }
        }
        return effects
    }

    private mutating func childHealthy() -> [SpeakerEffect] {
        // A 60 s timer from an earlier child can fire after that child crashed. It counts only
        // while a child runs; the app also cancels the timer when the child exits.
        guard phase == .running, stopReason == nil else { return [] }
        policy.markHealthy()
        return []
    }

    private mutating func childStartFailed(log: [String]) -> [SpeakerEffect] {
        let reason = stopReason
        stopReason = nil
        restartPending = false
        var effects = cleanUpSession()
        phase = .stopped
        switch reason {
        case .blocker?:
            break
        case .userOff?, .settingsRestart?:
            // Same as `childExited`: if the user turned the speaker back on, start again.
            if wantsOn { effects.append(.runPreflight) }
        case nil:
            if wantsOn {
                lastFailureLog = log
                awaitingRestartPreflight = true
                effects.append(.runPreflight)
            }
        }
        return effects
    }

    private mutating func restartTimerFired() -> [SpeakerEffect] {
        guard wantsOn, phase == .waitingToRestart else { return [] }
        phase = .stopped
        return [.runPreflight]
    }

    private mutating func settingsNeedRestart() -> [SpeakerEffect] {
        guard wantsOn else { return [] }
        if sessionActive {
            restartPending = true
            return []
        }
        guard phase == .running || phase == .starting else { return [] }
        phase = .stopping
        stopReason = .settingsRestart
        return [.stopChild]
    }

    // MARK: - Sessions and notifications

    /// Session metadata counts only from a child that runs and is not being stopped.
    private var acceptsMetadata: Bool {
        wantsOn && phase == .running && stopReason == nil
    }

    private mutating func sessionBegan() -> [SpeakerEffect] {
        // A pbeg that was queued behind a turn-off or a stop belongs to a child on its way out.
        guard acceptsMetadata else { return [] }
        var effects: [SpeakerEffect] = []
        var forgottenSenderID: String?
        if let quiet = quietSenderID {
            quietSenderID = nil
            forgottenSenderID = quiet
            effects.append(.cancelSenderForget)
        }
        sessionActive = true
        notification = .none
        if let storedSenderID, storedSenderID == forgottenSenderID {
            // A pause and resume from the same sender: no second notification.
            notification = .notified
            return effects
        }
        if let storedDeviceName {
            notification = .notified
            effects.append(.notifyDeviceStarted(storedDeviceName))
        } else {
            notification = .gracePending
            effects.append(.scheduleNotifyGrace(after: 0.5))
        }
        return effects
    }

    private mutating func sessionEnded() -> [SpeakerEffect] {
        guard sessionActive else { return [] }
        var effects: [SpeakerEffect] = []
        if notification == .gracePending { effects.append(.cancelNotifyGrace) }
        let endedSenderID = storedSenderID
        let notifiedOrQuiet = notification == .notified
        sessionActive = false
        storedDeviceName = nil
        storedSenderID = nil
        notification = .none
        if let endedSenderID, notifiedOrQuiet, !restartPending {
            quietSenderID = endedSenderID
            effects.append(.scheduleSenderForget(after: 300))
        }
        if restartPending {
            restartPending = false
            phase = .stopping
            stopReason = .settingsRestart
            effects.append(.stopChild)
        }
        return effects
    }

    private mutating func deviceName(_ name: String) -> [SpeakerEffect] {
        // An empty snam counts as missing.
        let name = name.isEmpty ? nil : name
        // The metadata reader outlives the child: an snam buffered by a stopped child must not
        // reach the next session.
        guard acceptsMetadata else { return [] }
        storedDeviceName = name
        guard sessionActive, notification == .gracePending, let name else { return [] }
        notification = .notified
        return [.cancelNotifyGrace, .notifyDeviceStarted(name)]
    }

    private mutating func notifyGraceFired() -> [SpeakerEffect] {
        guard sessionActive, notification == .gracePending else { return [] }
        notification = .notified
        return [.notifyDeviceStarted(nil)]
    }

    private mutating func senderID(_ id: String) -> [SpeakerEffect] {
        // An empty daid counts as missing. Like snam, it counts only from a running child.
        guard acceptsMetadata else { return [] }
        storedSenderID = id.isEmpty ? nil : id
        return []
    }

    private mutating func senderForgetFired() -> [SpeakerEffect] {
        quietSenderID = nil
        return []
    }

    /// Ends the session, clears the name and sender, and forgets the quiet
    /// sender. A child exit, a turn-off, and a blocker all go through here.
    /// The caller appends its own effects after the two cancellations.
    private mutating func cleanUpSession() -> [SpeakerEffect] {
        var effects: [SpeakerEffect] = []
        if notification == .gracePending { effects.append(.cancelNotifyGrace) }
        if quietSenderID != nil {
            effects.append(.cancelSenderForget)
            quietSenderID = nil
        }
        sessionActive = false
        storedDeviceName = nil
        storedSenderID = nil
        notification = .none
        return effects
    }

    private enum StopReason: Equatable, Sendable {
        case userOff
        case blocker
        case settingsRestart
    }

    private enum NotificationState: Equatable, Sendable {
        case none
        case gracePending
        case notified
    }
}
