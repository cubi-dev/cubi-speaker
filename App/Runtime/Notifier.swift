import Foundation
import os
import UserNotifications

/// Posts the "device started playing" system notification. The speaker machine already limits it
/// to once per session. Notifications exist only in an app bundle: the test and CLI hosts have no
/// notification runtime, and `UNUserNotificationCenter.current()` crashes there.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let logger = Logger(subsystem: "dev.cubi.speaker", category: "notify")
    private let isApp = Bundle.main.bundleURL.pathExtension == "app"

    func deviceStarted(_ device: String?, speakerName: String) {
        guard isApp else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        // The user can change the permission in System Settings at any time, so read it fresh.
        center.getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            Task { @MainActor [weak self] in
                self?.handle(status, device: device, speakerName: speakerName)
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    private func handle(_ status: UNAuthorizationStatus, device: String?, speakerName: String) {
        logger.debug("device started, notification permission \(Self.describe(status), privacy: .public)")
        switch status {
        case .authorized, .provisional:
            post(device: device, speakerName: speakerName)
        case .notDetermined:
            requestAuthorization(device: device, speakerName: speakerName)
        case .denied:
            break
        @unknown default:
            break
        }
    }

    private static func describe(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: "not asked yet"
        case .denied: "denied"
        case .authorized: "allowed"
        case .provisional: "provisional"
        @unknown default: "unknown"
        }
    }

    private func requestAuthorization(device: String?, speakerName: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] granted, error in
            let errorMessage = error.map { String(describing: $0) }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let errorMessage {
                    logger.error("notification authorization failed: \(errorMessage, privacy: .public)")
                }
                guard granted else { return }
                post(device: device, speakerName: speakerName)
            }
        }
    }

    private func post(device: String?, speakerName: String) {
        let content = UNMutableNotificationContent()
        content.title = speakerName
        if let device {
            content.body = String(localized: "\(device) started playing.")
        } else {
            content.body = String(localized: "Someone started playing.")
        }
        content.sound = .default

        let request = UNNotificationRequest(identifier: UUID().uuidString,
                                            content: content,
                                            trigger: nil)
        let logger = self.logger
        UNUserNotificationCenter.current().add(request) { error in
            guard let error else { return }
            logger.error("notification post failed: \(String(describing: error), privacy: .public)")
        }
    }
}
