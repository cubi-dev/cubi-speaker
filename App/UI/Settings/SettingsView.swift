import SpeakerCore
import SwiftUI

/// The four settings panes, in sidebar order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, speaker, display, about

    var id: String { rawValue }

    /// Used for both the sidebar row and the window title, so they never disagree.
    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .speaker: String(localized: "Speaker")
        case .display: String(localized: "Display")
        case .about: String(localized: "About")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .speaker: "hifispeaker.fill"
        case .display: "rectangle.topthird.inset.filled"
        case .about: "info.circle"
        }
    }

    var tileColor: Color {
        switch self {
        case .general: .gray
        case .speaker: .blue
        case .display: .purple
        case .about: .gray
        }
    }
}

/// The split view inside `SettingsWindowController`: a fixed sidebar and one grouped form.
struct SettingsView: View {
    let model: AppModel
    let onPaneChange: (SettingsPane) -> Void

    @State private var selection: SettingsPane? = .general

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(SettingsPane.allCases, selection: nonEmptySelection) { pane in
                SidebarRow(pane: pane)
                    .tag(pane)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 180, max: 180)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
                .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: selection) { _, pane in
            if let pane {
                onPaneChange(pane)
            }
        }
    }

    /// ⌘-clicking the selected row or clicking empty sidebar space would clear the selection
    /// and leave the title on the old pane, so a nil selection is ignored.
    private var nonEmptySelection: Binding<SettingsPane?> {
        Binding(
            get: { selection },
            set: { pane in
                if let pane {
                    selection = pane
                }
            }
        )
    }

    @ViewBuilder private var detail: some View {
        switch selection ?? .general {
        case .general:
            GeneralPane(model: model)
        case .speaker:
            SpeakerPane(model: model)
        case .display:
            DisplayPane(model: model)
        case .about:
            AboutPane(model: model)
        }
    }
}

/// One sidebar row: the spec's colored tile with a white symbol, then the pane name.
private struct SidebarRow: View {
    let pane: SettingsPane

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(pane.tileColor)
                .frame(width: 20, height: 20)
                .overlay {
                    Image(systemName: pane.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .accessibilityHidden(true)

            Text(pane.title)
        }
    }
}

/// Binds one `SpeakerSettings` field to `AppModel.update`, which validates, saves, and
/// restarts the child when the field needs it.
@MainActor
func settingBinding<Value>(_ keyPath: WritableKeyPath<SpeakerSettings, Value>,
                           model: AppModel) -> Binding<Value> {
    Binding(
        get: { model.settings[keyPath: keyPath] },
        set: { value in
            model.update { $0[keyPath: keyPath] = value }
        }
    )
}
