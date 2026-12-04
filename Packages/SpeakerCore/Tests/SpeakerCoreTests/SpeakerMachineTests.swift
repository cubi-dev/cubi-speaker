import Testing
@testable import SpeakerCore

/// Turns the speaker on, answers the preflight cleanly, and lets the child start.
private func runningMachine() -> SpeakerMachine {
    var machine = SpeakerMachine(wantsOn: true)
    _ = machine.handle(.userTurnedOn)
    _ = machine.handle(.preflightFinished(nil))
    _ = machine.handle(.childStarted)
    return machine
}

/// One unexpected exit, a clean preflight, so the machine waits for the first
/// restart (1 s).
private func waitingMachine() -> SpeakerMachine {
    var machine = runningMachine()
    _ = machine.handle(.childExited(log: []))
    _ = machine.handle(.preflightFinished(nil))
    return machine
}

/// Fails the child five times: the first exit schedules 1 s, the restarts take
/// 2, 4, 8 and 16 s, and the sixth exit exhausts the policy.
private func gaveUpMachine(log: [String] = ["x"]) -> SpeakerMachine {
    var machine = runningMachine()
    _ = machine.handle(.childExited(log: log))
    _ = machine.handle(.preflightFinished(nil))
    for _ in 0..<4 {
        _ = machine.handle(.restartTimerFired)
        _ = machine.handle(.preflightFinished(nil))
        _ = machine.handle(.childStarted)
        _ = machine.handle(.childExited(log: log))
        _ = machine.handle(.preflightFinished(nil))
    }
    _ = machine.handle(.restartTimerFired)
    _ = machine.handle(.preflightFinished(nil))
    _ = machine.handle(.childStarted)
    _ = machine.handle(.childExited(log: log))
    _ = machine.handle(.preflightFinished(nil))
    return machine
}

/// "S" plays a session, notifies without a name, and ends: the sender is
/// remembered as quiet with a 300 s forget timer.
private func machineAfterQuietSender() -> SpeakerMachine {
    var machine = runningMachine()
    _ = machine.handle(.senderID("S"))
    _ = machine.handle(.sessionBegan)
    _ = machine.handle(.notifyGraceFired)
    _ = machine.handle(.sessionEnded)
    return machine
}

@Test func offHidesProblems() {
    var machine = SpeakerMachine(wantsOn: false)
    #expect(machine.handle(.preflightFinished(.builtInReceiverOn)) == [])
    #expect(machine.displayedProblem == nil)
    #expect(machine.icon == .off)
}

@Test func turnOnRunsPreflightThenStarts() {
    var machine = SpeakerMachine(wantsOn: false)
    #expect(machine.handle(.userTurnedOn) == [.runPreflight])
    #expect(machine.wantsOn)
    #expect(machine.phase == .stopped)

    // Turning on an already-on speaker changes nothing.
    #expect(machine.handle(.userTurnedOn) == [])

    #expect(machine.handle(.preflightFinished(nil)) == [.startChild])
    #expect(machine.phase == .starting)
    #expect(machine.handle(.childStarted) == [])
    #expect(machine.phase == .running)
}

@Test func blockerStopsRunningChild() {
    var machine = runningMachine()
    #expect(machine.handle(.preflightFinished(.builtInReceiverOn)) == [.stopChild])
    #expect(machine.phase == .stopping)
    #expect(machine.displayedProblem == .builtInReceiverOn)
    #expect(machine.icon == .needsAttention)
}

@Test func blockerGoneStartsWithoutRetry() {
    var machine = runningMachine()
    #expect(machine.handle(.preflightFinished(.builtInReceiverOn)) == [.stopChild])
    // The exit was asked for, so it is not a crash and schedules no restart.
    #expect(machine.handle(.childExited(log: [])) == [])
    #expect(machine.phase == .stopped)
    #expect(machine.handle(.preflightFinished(nil)) == [.startChild])
    #expect(machine.phase == .starting)
}

@Test func unexpectedExitBacksOff() {
    let log = ["stderr line"]
    var machine = runningMachine()
    #expect(machine.handle(.childExited(log: log)) == [.runPreflight])
    #expect(machine.handle(.preflightFinished(nil)) == [.scheduleRestart(after: 1)])
    #expect(machine.phase == .waitingToRestart)

    for delay in [2.0, 4.0, 8.0, 16.0] {
        #expect(machine.handle(.restartTimerFired) == [.runPreflight])
        #expect(machine.handle(.preflightFinished(nil)) == [.startChild])
        #expect(machine.handle(.childStarted) == [])
        #expect(machine.handle(.childExited(log: log)) == [.runPreflight])
        #expect(machine.handle(.preflightFinished(nil)) == [.scheduleRestart(after: delay)])
        #expect(machine.phase == .waitingToRestart)
    }

    // The fifth restart runs, then the child fails again: give up.
    #expect(machine.handle(.restartTimerFired) == [.runPreflight])
    #expect(machine.handle(.preflightFinished(nil)) == [.startChild])
    #expect(machine.handle(.childStarted) == [])
    #expect(machine.handle(.childExited(log: log)) == [.runPreflight])
    #expect(machine.handle(.preflightFinished(nil)) == [])
    #expect(machine.phase == .gaveUp)
    #expect(machine.displayedProblem == .gaveUp(log: log))
    #expect(machine.icon == .needsAttention)
}

@Test func startFailureCountsAsFailure() {
    var machine = SpeakerMachine(wantsOn: false)
    #expect(machine.handle(.userTurnedOn) == [.runPreflight])
    #expect(machine.handle(.preflightFinished(nil)) == [.startChild])
    #expect(machine.phase == .starting)
    #expect(machine.handle(.childStartFailed(log: ["x"])) == [.runPreflight])
    #expect(machine.handle(.preflightFinished(nil)) == [.scheduleRestart(after: 1)])
    #expect(machine.phase == .waitingToRestart)
}

@Test func popoverPreflightKeepsGaveUp() {
    var machine = gaveUpMachine()
    #expect(machine.phase == .gaveUp)
    #expect(machine.handle(.preflightFinished(nil)) == [])
    #expect(machine.phase == .gaveUp)
    #expect(machine.displayedProblem == .gaveUp(log: ["x"]))
}

@Test func popoverPreflightKeepsBackoff() {
    var machine = waitingMachine()
    #expect(machine.phase == .waitingToRestart)
    #expect(machine.handle(.preflightFinished(nil)) == [])
    #expect(machine.phase == .waitingToRestart)
}

@Test func blockerDuringBackoffCancels() {
    var machine = waitingMachine()
    #expect(machine.handle(.preflightFinished(.builtInReceiverOn)) == [.cancelRestart])
    #expect(machine.phase == .stopped)
    #expect(machine.displayedProblem == .builtInReceiverOn)
}

@Test func retryAfterGivingUp() {
    var machine = gaveUpMachine()
    #expect(machine.handle(.userRetried) == [.runPreflight])
    #expect(machine.displayedProblem == nil)
    #expect(machine.phase == .stopped)
    #expect(machine.handle(.preflightFinished(nil)) == [.startChild])
    #expect(machine.handle(.childStarted) == [])
    #expect(machine.handle(.childExited(log: ["x"])) == [.runPreflight])
    #expect(machine.handle(.preflightFinished(nil)) == [.scheduleRestart(after: 1)])
}

@Test func healthyResetsBackoff() {
    var machine = runningMachine()
    #expect(machine.handle(.childExited(log: [])) == [.runPreflight])
    #expect(machine.handle(.preflightFinished(nil)) == [.scheduleRestart(after: 1)])
    #expect(machine.handle(.restartTimerFired) == [.runPreflight])
    #expect(machine.handle(.preflightFinished(nil)) == [.startChild])
    #expect(machine.handle(.childStarted) == [])
    #expect(machine.handle(.childHealthy) == [])
    #expect(machine.handle(.childExited(log: [])) == [.runPreflight])
    #expect(machine.handle(.preflightFinished(nil)) == [.scheduleRestart(after: 1)])
}

@Test func userStopIsNotACrash() {
    var machine = runningMachine()
    #expect(machine.handle(.userTurnedOff) == [.stopChild])
    #expect(machine.phase == .stopping)
    #expect(machine.handle(.childExited(log: [])) == [])
    #expect(machine.phase == .stopped)
    #expect(machine.icon == .off)
}

@Test func turnOffWhileWaiting() {
    var machine = waitingMachine()
    #expect(machine.handle(.userTurnedOff) == [.cancelRestart])
    #expect(machine.phase == .stopped)
    #expect(machine.wantsOn == false)
    #expect(machine.displayedProblem == nil)
}

@Test func settingsWaitForSessionEnd() {
    var machine = runningMachine()
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
    #expect(machine.handle(.settingsNeedRestart) == [])
    #expect(machine.restartPending)
    #expect(machine.handle(.sessionEnded) == [.cancelNotifyGrace, .stopChild])
    #expect(machine.phase == .stopping)
    #expect(machine.handle(.childExited(log: [])) == [.runPreflight])
    #expect(machine.handle(.preflightFinished(nil)) == [.startChild])
}

@Test func settingsRestartAtOnceWhenIdle() {
    var machine = runningMachine()
    #expect(machine.handle(.settingsNeedRestart) == [.stopChild])
    #expect(machine.phase == .stopping)
    #expect(machine.restartPending == false)
}

@Test func crashEndsSession() {
    var machine = runningMachine()
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
    #expect(machine.handle(.deviceName("X")) == [.cancelNotifyGrace, .notifyDeviceStarted("X")])
    #expect(machine.sessionActive)
    #expect(machine.handle(.childExited(log: [])) == [.runPreflight])
    #expect(machine.sessionActive == false)
}

@Test func notifyNameBeforeSession() {
    var machine = runningMachine()
    #expect(machine.handle(.deviceName("X")) == [])
    #expect(machine.handle(.sessionBegan) == [.notifyDeviceStarted("X")])
    #expect(machine.handle(.deviceName("Y")) == [])
}

@Test func notifyNameDuringGrace() {
    var machine = runningMachine()
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
    #expect(machine.handle(.deviceName("X")) == [.cancelNotifyGrace, .notifyDeviceStarted("X")])
    #expect(machine.handle(.notifyGraceFired) == [])
}

@Test func notifyWithoutName() {
    var machine = runningMachine()
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
    #expect(machine.handle(.notifyGraceFired) == [.notifyDeviceStarted(nil)])
    #expect(machine.handle(.deviceName("X")) == [])
}

@Test func nameDoesNotLeakIntoNextSession() {
    var machine = runningMachine()
    #expect(machine.handle(.deviceName("A")) == [])
    #expect(machine.handle(.sessionBegan) == [.notifyDeviceStarted("A")])
    #expect(machine.handle(.sessionEnded) == [])
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
}

@Test func sessionEndCancelsGrace() {
    var machine = runningMachine()
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
    let effects = machine.handle(.sessionEnded)
    #expect(effects == [.cancelNotifyGrace])
    #expect(effects.contains(.cancelNotifyGrace))
    #expect(machine.handle(.notifyGraceFired) == [])
}

@Test func notifiesAgainForNewSession() {
    // Review Focus 5: a new sender is not covered by the previous session.
    var machine = runningMachine()
    #expect(machine.handle(.deviceName("A")) == [])
    #expect(machine.handle(.sessionBegan) == [.notifyDeviceStarted("A")])
    #expect(machine.handle(.sessionEnded) == [])
    #expect(machine.handle(.deviceName("B")) == [])
    #expect(machine.handle(.sessionBegan) == [.notifyDeviceStarted("B")])
}

@Test func resumeFromSameSenderIsQuiet() {
    var machine = runningMachine()
    #expect(machine.handle(.senderID("S")) == [])
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
    #expect(machine.handle(.notifyGraceFired) == [.notifyDeviceStarted(nil)])
    #expect(machine.handle(.sessionEnded) == [.scheduleSenderForget(after: 300)])

    // The pause: the same sender resumes and the session stays quiet.
    #expect(machine.handle(.senderID("S")) == [])
    #expect(machine.handle(.sessionBegan) == [.cancelSenderForget])
    #expect(machine.handle(.deviceName("X")) == [])
    #expect(machine.handle(.sessionEnded) == [.scheduleSenderForget(after: 300)])
}

@Test func otherSenderNotifies() {
    var machine = machineAfterQuietSender()
    #expect(machine.handle(.senderID("T")) == [])
    #expect(machine.handle(.sessionBegan) == [.cancelSenderForget, .scheduleNotifyGrace(after: 0.5)])
}

@Test func interleavedSenderResetsMemory() {
    var machine = machineAfterQuietSender()
    // A session with no sender ID forgets the remembered sender.
    #expect(machine.handle(.sessionBegan) == [.cancelSenderForget, .scheduleNotifyGrace(after: 0.5)])
    #expect(machine.handle(.notifyGraceFired) == [.notifyDeviceStarted(nil)])
    #expect(machine.handle(.sessionEnded) == [])

    // "S" comes back, but the interleaved session forgot it.
    #expect(machine.handle(.senderID("S")) == [])
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
}

@Test func forgottenSenderNotifies() {
    var machine = machineAfterQuietSender()
    #expect(machine.handle(.senderForgetFired) == [])
    #expect(machine.handle(.senderID("S")) == [])
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
}

@Test func abortedGraceIsNotRemembered() {
    var machine = runningMachine()
    #expect(machine.handle(.senderID("S")) == [])
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
    // The session ended before it notified, so the sender is not remembered.
    #expect(machine.handle(.sessionEnded) == [.cancelNotifyGrace])
    #expect(machine.handle(.senderID("S")) == [])
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
}

@Test func noForgetTimerWhenRestarting() {
    var machine = runningMachine()
    #expect(machine.handle(.senderID("S")) == [])
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
    #expect(machine.handle(.notifyGraceFired) == [.notifyDeviceStarted(nil)])
    #expect(machine.handle(.settingsNeedRestart) == [])
    #expect(machine.restartPending)
    #expect(machine.handle(.sessionEnded) == [.stopChild])
}

@Test func childExitClearsNameAndGrace() {
    var machine = runningMachine()
    // A name between sessions is kept for the next session...
    #expect(machine.handle(.deviceName("X")) == [])
    #expect(machine.handle(.childExited(log: [])) == [.runPreflight])

    // ...but the exit cleared it.
    #expect(machine.handle(.preflightFinished(nil)) == [.scheduleRestart(after: 1)])
    #expect(machine.handle(.restartTimerFired) == [.runPreflight])
    #expect(machine.handle(.preflightFinished(nil)) == [.startChild])
    #expect(machine.handle(.childStarted) == [])
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])

    let effects = machine.handle(.childExited(log: []))
    #expect(effects.first == .cancelNotifyGrace)
    #expect(effects == [.cancelNotifyGrace, .runPreflight])
    #expect(machine.handle(.notifyGraceFired) == [])
}

@Test func turnOffMidPauseForgetsSender() {
    var machine = machineAfterQuietSender()
    #expect(machine.handle(.userTurnedOff) == [.cancelSenderForget, .stopChild])
}

@Test func turnOffCancelsGrace() {
    var machine = runningMachine()
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
    #expect(machine.handle(.userTurnedOff) == [.cancelNotifyGrace, .stopChild])
    #expect(machine.handle(.notifyGraceFired) == [])
}

@Test func turnOnAfterGivingUpRestartsBackoff() {
    // Turning the speaker off and on is a fresh start: the first crash backs off again.
    var machine = gaveUpMachine()
    #expect(machine.handle(.userTurnedOff) == [])
    #expect(machine.handle(.userTurnedOn) == [.runPreflight])
    #expect(machine.handle(.preflightFinished(nil)) == [.startChild])
    #expect(machine.handle(.childStarted) == [])
    #expect(machine.handle(.childExited(log: ["y"])) == [.runPreflight])
    #expect(machine.handle(.preflightFinished(nil)) == [.scheduleRestart(after: 1)])
}

@Test func startFailureAfterOffAndOnStartsAgain() {
    // The user turns off and on again while a start is in flight, and the start throws.
    var machine = SpeakerMachine(wantsOn: false)
    _ = machine.handle(.userTurnedOn)
    #expect(machine.handle(.preflightFinished(nil)) == [.startChild])
    #expect(machine.handle(.userTurnedOff) == [.stopChild])
    _ = machine.handle(.userTurnedOn)
    #expect(machine.handle(.childStartFailed(log: ["x"])) == [.runPreflight])
}

@Test func healthyCountsOnlyWhileRunning() {
    // Review 8-13 (Opus F1): a 60 s timer from an earlier child must not reset the backoff
    // while the machine waits to restart or is stopped.
    var machine = runningMachine()
    _ = machine.handle(.childExited(log: ["x"]))
    _ = machine.handle(.preflightFinished(nil))          // scheduleRestart(after: 1)
    #expect(machine.handle(.childHealthy) == [])          // stale, ignored
    _ = machine.handle(.restartTimerFired)
    _ = machine.handle(.preflightFinished(nil))
    _ = machine.handle(.childStarted)
    _ = machine.handle(.childExited(log: ["x"]))
    #expect(machine.handle(.preflightFinished(nil)) == [.scheduleRestart(after: 2)])
}

@Test func sessionWhileOffOrStoppingDoesNotNotify() {
    // Review 8-13 (Opus F3): a pbeg queued behind a turn-off must not notify.
    var machine = runningMachine()
    _ = machine.handle(.userTurnedOff)
    #expect(machine.handle(.sessionBegan) == [])
    #expect(machine.sessionActive == false)
    #expect(machine.handle(.notifyGraceFired) == [])

    var restarting = runningMachine()
    _ = restarting.handle(.settingsNeedRestart)          // idle: stopChild, phase stopping
    #expect(restarting.handle(.sessionBegan) == [])
}

@Test func lateNameAndSenderWhileOffAreDropped() {
    // Re-review 8-13 (gpt-6-luna max F2): snam and daid that arrive after a turn-off must not
    // reach the next session.
    var machine = runningMachine()
    _ = machine.handle(.userTurnedOff)
    _ = machine.handle(.childExited(log: []))
    // The metadata reader outlives the child, so buffered snam and daid can land now.
    _ = machine.handle(.deviceName("Old"))
    _ = machine.handle(.senderID("S"))
    _ = machine.handle(.userTurnedOn)
    _ = machine.handle(.preflightFinished(nil))
    _ = machine.handle(.childStarted)
    #expect(machine.handle(.sessionBegan) == [.scheduleNotifyGrace(after: 0.5)])
}
