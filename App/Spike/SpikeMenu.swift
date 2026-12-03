import SwiftUI

struct SpikeMenu: View {
    let speaker: SpikeSpeaker
    @Bindable var lock: LockSpike

    var body: some View {
        Text(speaker.status)
        Button("Start spike speaker") { speaker.start() }
            .disabled(speaker.isRunning)
        Button("Stop") { speaker.stop() }
            .disabled(!speaker.isRunning)

        Divider()

        Picker("Lock screen variant", selection: $lock.variant) {
            ForEach(LockVariant.allCases) { variant in
                Text(variant.title).tag(variant)
            }
        }
        Text(lock.lastLock)
        Text(skyLightSummary)

        Divider()

        Button("Quit") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var skyLightSummary: String {
        let bridge = SkyLightBridge.shared
        return "SkyLight: lock screen \(bridge.canDelegateToLockScreen ? "yes" : "no"), full screen \(bridge.canDetectFullScreen ? "yes" : "no")"
    }
}
