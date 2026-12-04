import SpeakerCore
import SwiftUI

/// The menu bar icon: one template SF Symbol per state, plus the song title when the
/// Display setting asks for it.
struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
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

    private var symbol: String {
        switch model.machine.icon {
        case .off: "speaker.slash"
        case .ready: "hifispeaker"
        case .playing: "hifispeaker.fill"
        case .needsAttention: "exclamationmark.triangle"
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
