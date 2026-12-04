import AppKit
import Combine
import SpeakerCore
import SwiftUI

/// The 320 pt popover behind the menu bar icon.
///
/// The MenuBarExtra window supplies the system material, so this view adds no material
/// or `glassEffect` of its own. The artwork accent is the only color it introduces.
struct StatusPopover: View {
    let model: AppModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var popoverWindow = PopoverWindowBox()
    @State private var showsPaused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if hasBody {
                content
                Divider()
            }
            footer
        }
        .frame(width: 320)
        .background(WindowReader { adopt($0) })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let keyWindow = note.object as? NSWindow,
                  keyWindow === popoverWindow.window
            else { return }
            runPreflight()
        }
        .task(id: model.nowPlaying.isPaused) { await updatePaused() }
        .animation(animation, value: model.machine.icon)
        .animation(animation, value: model.machine.restartPending)
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(model.settings.speakerName)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Toggle("Speaker on", isOn: speakerOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityLabel(Text("Speaker on"))
            }

            Text(statusText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
                .animation(animation, value: statusText)

            if hasNotes {
                VStack(alignment: .leading, spacing: 2) {
                    outputNote
                    if model.machine.wantsOn, let note = model.versionNote {
                        Text(LocalizedStringKey(note))
                    }
                    if model.machine.restartPending {
                        Text("Changes apply when playback stops.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
    }

    private var speakerOn: Binding<Bool> {
        Binding(get: { model.machine.wantsOn },
                set: { model.setSpeakerOn($0) })
    }

    private var statusText: String {
        switch model.machine.icon {
        case .off:
            String(localized: "Off")
        case .ready:
            String(localized: "Ready, waiting for AirPlay")
        case .needsAttention:
            String(localized: "Needs attention")
        case .playing:
            if showsPaused {
                String(localized: "Paused")
            } else if let device = model.nowPlaying.deviceName, !device.isEmpty {
                String(localized: "Playing from \(device)")
            } else {
                String(localized: "Playing")
            }
        }
    }

    private var hasNotes: Bool {
        if case .missing = model.outputResolution { return true }
        return (model.machine.wantsOn && model.versionNote != nil) || model.machine.restartPending
    }

    @ViewBuilder private var outputNote: some View {
        if case let .missing(saved, playingOn) = model.outputResolution {
            if let playingOn {
                Text("\(saved.name) isn't connected. Playing on \(playingOn.name).")
            } else {
                Text("\(saved.name) isn't connected. No output device is available.")
            }
        }
    }

    // MARK: - Content

    private var hasBody: Bool {
        if model.machine.displayedProblem != nil { return true }
        switch model.machine.icon {
        case .ready, .playing: return true
        case .off, .needsAttention: return false
        }
    }

    @ViewBuilder private var content: some View {
        if let problem = model.machine.displayedProblem {
            ProblemCard(problem: problem, log: model.lastLog) {
                model.retry()
            }
            .padding(16)
        } else {
            switch model.machine.icon {
            case .off:
                EmptyView()
            case .ready:
                readyHint
                    .padding(16)
            case .playing:
                NowPlayingBlock(model: model, showsPaused: showsPaused)
                    .padding(16)
            case .needsAttention:
                // The machine always pairs needsAttention with a displayed problem.
                EmptyView()
            }
        }
    }

    private var readyHint: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "hifispeaker")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("On your iPhone: Control Center → AirPlay → \(model.settings.speakerName)")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button("Not showing on your iPhone?") {
                SystemSettingsLink.open(
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork",
                    fallback: "x-apple.systempreferences:com.apple.preference.security"
                )
            }
            .buttonStyle(.link)
            .font(.caption)
            .help("Turn on “shairport-sync” in Local Network.")
            .padding(.leading, 30)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 16) {
            // Task 17 adds the Settings scene behind this link.
            SettingsLink {
                Text("Settings…")
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)

            Spacer(minLength: 8)

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q", modifiers: .command)
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Preflight and pause delay

    private func runPreflight() {
        Task { await model.runPreflight() }
    }

    /// The popover's view can be kept between openings, so the window is captured once and
    /// compared by identity instead of running preflight on view appear.
    private func adopt(_ window: NSWindow?) {
        guard popoverWindow.window !== window else { return }
        popoverWindow.window = window
        if window?.isKeyWindow == true {
            runPreflight()
        }
    }

    /// `pfls` arrives before the resume that often follows it; show "Paused" only when the
    /// sender stays paused past 0.3 s.
    private func updatePaused() async {
        guard model.nowPlaying.isPaused else {
            showsPaused = false
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(300))
        } catch {
            return
        }
        guard !Task.isCancelled, model.nowPlaying.isPaused else { return }
        withAnimation(animation) {
            showsPaused = true
        }
    }

    private var animation: Animation {
        reduceMotion
            ? .easeInOut(duration: 0.2)
            : .spring(response: 0.35, dampingFraction: 0.82)
    }
}

// MARK: - Window capture

private struct WindowReader: NSViewRepresentable {
    let onWindow: @MainActor (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowProbeView {
        let view = WindowProbeView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: WindowProbeView, context: Context) {
        nsView.onWindow = onWindow
        nsView.reportWindow()
    }
}

private final class WindowProbeView: NSView {
    var onWindow: (@MainActor (NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reportWindow()
    }

    func reportWindow() {
        onWindow?(window)
    }
}

/// A reference box, so capturing the window during a view update mutates no SwiftUI state.
@MainActor
private final class PopoverWindowBox {
    weak var window: NSWindow?
}
