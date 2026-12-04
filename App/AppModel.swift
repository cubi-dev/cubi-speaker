import AppKit
import Observation
import os
import SpeakerAudio
import SpeakerCore
import SwiftUI

/// Wires the pure speaker machine to the child process, the metadata pipe, and audio playback.
/// Every state change goes through `send`, which runs the reducer's effects in order.
@MainActor @Observable final class AppModel {
    private(set) var settings: SpeakerSettings
    private(set) var machine: SpeakerMachine
    private(set) var nowPlaying = NowPlaying()
    private(set) var artworkImage: NSImage?
    private(set) var accent: Color?
    private(set) var outputResolution: OutputResolution = .follow(current: nil)
    private(set) var outputPickerItems: [OutputPickerItem] = [.follow]
    private(set) var versionNote: String?
    private(set) var shairportBuild: ShairportBuild?
    private(set) var detectedBinaryPath: String?
    private(set) var lastLog: [String] = []

    var audioLevel: Float { ring.level }

    @ObservationIgnored private let paths: AppPaths
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let ring: AudioRingBuffer
    @ObservationIgnored private let audio: AudioOutputController
    @ObservationIgnored private let process: ShairportProcess
    @ObservationIgnored private let notifier = Notifier()
    @ObservationIgnored private let orphanCleanup: Task<Void, Never>
    @ObservationIgnored private var metadataReader: MetadataPipeReader?
    @ObservationIgnored private var restartTask: Task<Void, Never>?
    @ObservationIgnored private var healthTask: Task<Void, Never>?
    @ObservationIgnored private var notifyGraceTask: Task<Void, Never>?
    @ObservationIgnored private var senderForgetTask: Task<Void, Never>?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var stateObservers: [@MainActor () -> Void] = []
    @ObservationIgnored private var lastArtwork: Data?
    @ObservationIgnored private var published: PublishedState?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var preflightGeneration = 0
    @ObservationIgnored private var receiverRecheck: Task<Void, Never>?
    /// When the receiver rechecks give up. Set by every preflight the rechecks did not start.
    @ObservationIgnored private var receiverRecheckDeadline = Date.distantPast
    @ObservationIgnored private var terminating = false

    private let logger = Logger(subsystem: "dev.cubi.speaker", category: "app")
    private let metadataLogger = Logger(subsystem: "dev.cubi.speaker", category: "metadata")
    private let childLogger = Logger(subsystem: "dev.cubi.speaker", category: "child")

    init(paths: AppPaths = .live, defaults: UserDefaults = .standard) {
        self.paths = paths
        self.defaults = defaults
        // Kicked off before the synchronous settings load, so preflight only has to await it.
        self.orphanCleanup = Task.detached(priority: .utility) {
            ShairportProcess.cleanUpOrphan(paths: paths)
        }
        let loaded = SettingsStore.load(from: defaults,
                                        computerName: SystemProbes.computerName())
        self.settings = loaded
        self.machine = SpeakerMachine(wantsOn: loaded.turnOnWhenAppStarts)

        let ring = AudioRingBuffer()
        let player = AudioPlayer(ring: ring)
        let devices = OutputDevices()
        self.ring = ring
        self.audio = AudioOutputController(devices: devices, player: player, ring: ring)
        self.process = ShairportProcess(paths: paths)

        refreshOutputs()
        devices.onChange = { [weak self] in self?.outputsChanged() }
        process.onExit = { [weak self] log in self?.childExited(log: log) }
    }

    // MARK: - Launch and termination

    func start() {
        guard !started else { return }
        started = true

        do {
            try paths.prepare()
            let reader = MetadataPipeReader(path: paths.metadataPipe.path) { [weak self] events in
                self?.receive(events)
            }
            try reader.start()
            metadataReader = reader
            logger.notice("metadata pipe reader started")
        } catch {
            logger.error("metadata pipe reader failed: \(String(describing: error), privacy: .public)")
        }

        if machine.wantsOn {
            Task { await self.runPreflight() }
        }
    }

    func prepareForTermination() async {
        guard !terminating else { return }
        terminating = true
        healthTask?.cancel()
        healthTask = nil
        restartTask?.cancel()
        restartTask = nil
        notifyGraceTask?.cancel()
        notifyGraceTask = nil
        senderForgetTask?.cancel()
        senderForgetTask = nil

        await process.stop()
        await audio.detach()
        metadataReader?.cancel()
        metadataReader = nil
        endActivity()
        logger.notice("termination preparation finished")
    }

    // MARK: - User intent

    func setSpeakerOn(_ on: Bool) {
        guard machine.wantsOn != on else { return }
        let before = publishedSnapshot
        send(on ? .userTurnedOn : .userTurnedOff)
        if !on {
            // Metadata is dropped from here on, so a late `pend` cannot clear the track; clear
            // it now instead of waiting up to 2 s for the child to exit.
            audio.stopPlayback()
            resetNowPlaying(reason: "speaker turned off")
            publishIfChanged(since: before)
        }
    }

    func retry() {
        send(.userRetried)
    }

    func update(_ change: (inout SpeakerSettings) -> Void) {
        var draft = settings
        change(&draft)
        guard draft.validationErrors.isEmpty else { return }

        let before = publishedSnapshot
        let old = settings
        settings = draft
        SettingsStore.save(draft, to: defaults)
        if draft.output != old.output {
            refreshOutputs()
        }
        if draft.needsRestart(comparedTo: old) {
            send(.settingsNeedRestart)
        }
        publishIfChanged(since: before)
    }

    // MARK: - Effects

    private func send(_ event: SpeakerEvent) {
        let before = publishedSnapshot
        let effects = machine.handle(event)
        for effect in effects {
            run(effect)
        }
        updateActivity()
        publishIfChanged(since: before)
    }

    private func runEffects(of event: SpeakerEvent) {
        for effect in machine.handle(event) {
            run(effect)
        }
    }

    private func run(_ effect: SpeakerEffect) {
        // Stopping the child during termination looks like a crash to the machine; never let
        // that schedule a new child while the app quits.
        if terminating {
            switch effect {
            case .runPreflight, .startChild, .scheduleRestart, .scheduleNotifyGrace,
                 .scheduleSenderForget:
                logger.debug("skipped effect during termination")
                return
            default:
                break
            }
        }
        switch effect {
        case .runPreflight:
            Task { await self.runPreflight() }

        case .startChild:
            startChild()

        case .stopChild:
            Task { await self.process.stop() }

        case .scheduleRestart(let delay):
            restartTask?.cancel()
            restartTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.send(.restartTimerFired)
            }

        case .cancelRestart:
            restartTask?.cancel()
            restartTask = nil

        case .notifyDeviceStarted(let device):
            guard settings.notifyWhenDeviceStarts else { break }
            notifier.deviceStarted(device, speakerName: settings.speakerName)

        case .scheduleNotifyGrace(let delay):
            notifyGraceTask?.cancel()
            notifyGraceTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.send(.notifyGraceFired)
            }

        case .cancelNotifyGrace:
            notifyGraceTask?.cancel()
            notifyGraceTask = nil

        case .scheduleSenderForget(let delay):
            senderForgetTask?.cancel()
            senderForgetTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.send(.senderForgetFired)
            }

        case .cancelSenderForget:
            senderForgetTask?.cancel()
            senderForgetTask = nil
        }
    }

    // MARK: - Preflight

    func runPreflight() async {
        await runPreflight(fromRecheck: false)
    }

    private func runPreflight(fromRecheck: Bool) async {
        if !fromRecheck {
            receiverRecheckDeadline = Date().addingTimeInterval(Self.receiverRecheckWindow)
        }
        // Runs can overlap (turn on, off, on). Only the newest may report, so an older clean
        // probe cannot start the child over a newer blocker or overwrite the newer binary path.
        preflightGeneration += 1
        let generation = preflightGeneration
        await orphanCleanup.value

        let settings = self.settings
        let ourPID = process.pid
        let probes = await Task.detached(priority: .utility) {
            let binary = BinaryLocator.locate(override: settings.binaryPathOverride,
                                              isExecutable: SystemProbes.isExecutable)
            return (binary,
                    SystemProbes.receiverState(),
                    SystemProbes.foreignShairportPIDs(excluding: ourPID))
        }.value
        guard generation == preflightGeneration else { return }

        var build: ShairportBuild?
        if let binary = probes.0,
           let output = await SystemProbes.shairportVersion(binary: binary) {
            build = ShairportBuild(versionString: output)
        }
        guard generation == preflightGeneration else {
            logger.debug("dropped a stale preflight result")
            return
        }
        detectedBinaryPath = probes.0
        shairportBuild = build
        versionNote = build?.meetsMinimum == false ? String(localized: "Update recommended") : nil

        let problem = Preflight.firstProblem(PreflightInputs(binaryPath: probes.0,
                                                             receiver: probes.1,
                                                             foreignPIDs: probes.2))
        send(.preflightFinished(problem))
        scheduleReceiverRecheck()
    }

    /// While a built-in receiver card shows, check again every 3 s, so the speaker starts by
    /// itself once the owner turns the receiver off in System Settings (the card's button closes
    /// the popover) or restarts Control Center. Any other outcome, the speaker turned off, or a
    /// newer preflight ends the checks. They also stop 10 minutes after the last preflight they
    /// did not start: someone who keeps the receiver on for screen mirroring with the speaker
    /// still on would otherwise get a probe, and a `shairport-sync -V` launch, every 3 s for days.
    /// Opening the popover, Retry, or turning the speaker on starts a new 10 minutes.
    private func scheduleReceiverRecheck() {
        receiverRecheck?.cancel()
        receiverRecheck = nil
        guard Self.rechecksReceiver(machine.displayedProblem) else { return }
        guard Date() < receiverRecheckDeadline else {
            logger.notice("receiver rechecks stopped after 10 minutes; the next popover open resumes them")
            return
        }
        receiverRecheck = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, Self.rechecksReceiver(self.machine.displayedProblem) else { return }
            await self.runPreflight(fromRecheck: true)
        }
    }

    private static let receiverRecheckWindow: TimeInterval = 10 * 60

    private static func rechecksReceiver(_ problem: SpeakerProblem?) -> Bool {
        problem == .builtInReceiverOn || problem == .builtInReceiverHoldsPort
    }

    // MARK: - Child

    private func startChild() {
        healthTask?.cancel()
        healthTask = nil

        let errors = settings.validationErrors
        guard errors.isEmpty else {
            let message = errors.map(Self.describe).joined(separator: "; ")
            let log = ["Settings are invalid: \(message)"]
            lastLog = log
            logger.error("start blocked by invalid settings: \(message, privacy: .public)")
            send(.childStartFailed(log: log))
            return
        }

        guard let binary = detectedBinaryPath
            ?? BinaryLocator.locate(override: settings.binaryPathOverride,
                                    isExecutable: SystemProbes.isExecutable)
        else {
            let log = ["shairport-sync not found"]
            lastLog = log
            logger.error("start failed: shairport-sync not found")
            send(.childStartFailed(log: log))
            return
        }

        let expandsEnvironment = !(shairportBuild.map { $0.version < SemVer("5.6.0")! } ?? false)
        let options = ShairportOptions(name: settings.speakerName,
                                       password: settings.effectivePassword,
                                       startingVolumeDB: settings.startingVolumeDB,
                                       allowTakeover: settings.allowTakeover,
                                       pipePath: paths.metadataPipe.path,
                                       backend: .stdout,
                                       expandsEnvironment: expandsEnvironment)
        let config = ShairportConfigRenderer.render(options)

        do {
            let descriptor = try process.start(binary: binary, configText: config,
                                               readsStdout: true)
            // The start is synchronous: the machine hears its result before anything else.
            send(.childStarted)
            logger.notice("child started, pid \(self.process.pid ?? -1)")
            if let descriptor {
                audio.beginAttach(stdoutFD: descriptor)
            }
            healthTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.send(.childHealthy)
            }
        } catch {
            let log = ["Failed to start shairport-sync: \(error)"]
            lastLog = log
            logger.error("child start failed: \(String(describing: error), privacy: .public)")
            send(.childStartFailed(log: log))
        }
    }

    private func childExited(log: [String]) {
        let before = publishedSnapshot
        healthTask?.cancel()
        healthTask = nil
        lastLog = log
        for line in log {
            childLogger.notice("\(line, privacy: .private)")
        }

        // Reset and detach before the machine hears the exit, so any start it triggers sees a
        // clean state and an already pending detach.
        resetNowPlaying(reason: "child exit")
        audio.beginDetach()
        logger.debug("started audio detach after child exit")

        send(.childExited(log: log))
        publishIfChanged(since: before)
    }

    private func resetNowPlaying(reason: String) {
        nowPlaying = NowPlaying()
        artworkImage = nil
        accent = nil
        lastArtwork = nil
        endActivity()
        logger.debug("reset nowPlaying, artwork, accent and activity after \(reason, privacy: .public)")
    }

    // MARK: - Metadata

    private func receive(_ events: [MetadataEvent]) {
        // The FIFO outlives the child. A batch the old child wrote can reach the main queue after
        // its exit reset; only a running child's metadata may change what the UI shows.
        guard machine.wantsOn, machine.phase == .running else {
            metadataLogger.debug("dropped \(events.count) metadata events, no running child")
            return
        }
        let before = publishedSnapshot
        for event in events {
            logMetadata(event)
            nowPlaying.apply(event, at: Date())
            switch event {
            case .sessionBegan:
                audio.resumePlaybackIfInputActive()
                runEffects(of: .sessionBegan)
            case .sessionEnded:
                audio.stopPlayback()
                runEffects(of: .sessionEnded)
            case .deviceName(let name):
                runEffects(of: .deviceName(name))
            case .senderID(let id):
                runEffects(of: .senderID(id))
            default:
                break
            }
        }
        refreshArtwork()
        updateActivity()
        publishIfChanged(since: before)
    }

    private func refreshArtwork() {
        let artwork = nowPlaying.artwork
        guard artwork != lastArtwork else { return }
        lastArtwork = artwork

        guard let artwork else {
            artworkImage = nil
            accent = nil
            logger.debug("artwork cleared")
            return
        }
        artworkImage = NSImage(data: artwork)
        accent = ArtworkPalette.accent(fromImageData: artwork).map(Self.color)
        logger.debug("artwork decoded: \(artwork.count) bytes, accent \(self.accent == nil ? "none" : "found")")
    }

    private func logMetadata(_ event: MetadataEvent) {
        switch event {
        case .title(let text):
            metadataLogger.notice("title \(text, privacy: .private)")
        case .artist(let text):
            metadataLogger.notice("artist \(text, privacy: .private)")
        case .album(let text):
            metadataLogger.notice("album \(text, privacy: .private)")
        case .deviceName(let name):
            metadataLogger.notice("device \(name, privacy: .private)")
        case .senderID(let id):
            metadataLogger.notice("sender \(id, privacy: .private)")
        case .sessionBegan:
            metadataLogger.debug("session began")
        case .sessionEnded:
            metadataLogger.debug("session ended")
        case .paused:
            metadataLogger.debug("paused")
        case .resumed:
            metadataLogger.debug("resumed")
        case .trackBatchBegan:
            metadataLogger.debug("track batch began")
        case .trackBatchEnded:
            metadataLogger.debug("track batch ended")
        case .artwork(let data):
            metadataLogger.debug("artwork \(data?.count ?? 0) bytes")
        case .progress(let value):
            metadataLogger.debug("progress \(value.elapsed)/\(value.duration)")
        case .volume(let value):
            metadataLogger.debug("volume \(value.airplayDB) dB")
        }
    }

    // MARK: - Output

    private func refreshOutputs() {
        outputResolution = audio.apply(saved: settings.output)
        outputPickerItems = OutputResolver.pickerItems(saved: settings.output,
                                                       devices: audio.summaries)
    }

    private func outputsChanged() {
        let before = publishedSnapshot
        refreshOutputs()
        publishIfChanged(since: before)
    }

    // MARK: - Process activity

    private func updateActivity() {
        let wantsActivity = machine.icon == .playing && !nowPlaying.isPaused
        if wantsActivity, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep],
                reason: "Playing AirPlay audio")
            logger.debug("began process activity")
        } else if !wantsActivity {
            endActivity()
        }
    }

    private func endActivity() {
        guard let activity else { return }
        ProcessInfo.processInfo.endActivity(activity)
        self.activity = nil
        logger.debug("ended process activity")
    }

    // MARK: - Observation

    func addStateObserver(_ observer: @escaping @MainActor () -> Void) {
        stateObservers.append(observer)
    }

    private var publishedSnapshot: PublishedState {
        PublishedState(machine: machine,
                       settings: settings,
                       display: nowPlaying.display,
                       outputResolution: outputResolution,
                       outputPickerItems: outputPickerItems)
    }

    private func publishIfChanged(since previous: PublishedState) {
        // Compared with what observers last saw, not with `previous`: a nested send can move
        // the state away and back, and observers must still end on the current value.
        let current = publishedSnapshot
        guard published != current else { return }
        published = current
        let observers = stateObservers
        for observer in observers {
            observer()
        }
    }

    /// One color per appearance, both computed here once per artwork; the system picks the variant
    /// when it draws, so switching light and dark mode needs no new artwork.
    private static func color(_ rgb: RGB) -> Color {
        let light = nsColor(ArtworkPalette.legible(rgb, on: .light))
        let dark = nsColor(ArtworkPalette.legible(rgb, on: .dark))
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    private static func nsColor(_ rgb: RGB) -> NSColor {
        NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
    }

    private static func describe(_ error: SettingsError) -> String {
        switch error {
        case .nameEmpty: "name is empty"
        case .nameTooLong(let bytes): "name is \(bytes) bytes, over 50"
        case .nameHasControlCharacters: "name has control characters"
        case .nameHasPercent: "name has %"
        case .passwordHasControlCharacters: "password has control characters"
        }
    }

    private struct PublishedState: Equatable {
        var machine: SpeakerMachine
        var settings: SpeakerSettings
        var display: NowPlaying.DisplayState
        var outputResolution: OutputResolution
        var outputPickerItems: [OutputPickerItem]
    }
}
