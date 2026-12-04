import SpeakerCore
import SwiftUI

/// The menu bar icon: the lion template image for off, ready, and playing, the system warning
/// symbol when the speaker needs attention, plus the song title when the Display setting asks
/// for it. `scripts/design/menubar-lion.swift` draws the lion images.
struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 4) {
            icon
            if let title {
                Text(title)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    /// VoiceOver reads the state and the full title, not the truncated one.
    private var accessibilityText: String {
        let state = switch model.machine.icon {
        case .off: String(localized: "Off")
        case .ready: String(localized: "Ready")
        case .playing: String(localized: "Playing")
        case .needsAttention: String(localized: "Needs attention")
        }
        if model.machine.icon == .playing, let title = model.nowPlaying.title, !title.isEmpty {
            return String(localized: "cubi speaker, \(state), \(title)")
        }
        return String(localized: "cubi speaker, \(state)")
    }

    /// Template images, so macOS tints them for the light and dark menu bar.
    @ViewBuilder private var icon: some View {
        switch model.machine.icon {
        case .off: Image("MenuBarLionOff")
        case .ready: Image("MenuBarLionReady")
        case .playing: Image("MenuBarLionPlaying")
        case .needsAttention:
            Image(systemName: "exclamationmark.triangle")
                .symbolRenderingMode(.monochrome)
        }
    }

    /// At most 24 characters plus an ellipsis, per the spec.
    private var title: String? {
        guard model.machine.icon == .playing,
              model.settings.showTitleInMenuBar,
              let title = model.nowPlaying.title,
              !title.isEmpty
        else { return nil }
        return MenuBarTitle.truncate(title)
    }
}
