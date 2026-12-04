import AppKit
import SwiftUI

@main
struct CubiSpeakerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("cubi speaker", systemImage: "hifispeaker") {
            TemporaryMenu(model: appDelegate.model)
        }
    }
}

/// Task 14 placeholder until the real popover arrives in Task 15.
private struct TemporaryMenu: View {
    let model: AppModel

    var body: some View {
        Toggle("Speaker on", isOn: Binding(
            get: { model.machine.wantsOn },
            set: { model.setSpeakerOn($0) }
        ))
        Text(status)
        Divider()
        Button("Quit") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var status: String {
        let state = switch model.machine.icon {
        case .off: "Off"
        case .ready: "Ready"
        case .playing: "Playing"
        case .needsAttention: "Needs attention"
        }
        guard let title = model.nowPlaying.title, !title.isEmpty else { return state }
        return "\(state) — \(title)"
    }
}
