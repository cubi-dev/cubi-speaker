import SwiftUI

@main
struct CubiSpeakerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("cubi speaker", systemImage: "hifispeaker") {
            SpikeMenu(speaker: appDelegate.speaker, lock: appDelegate.lockSpike)
        }
    }
}
