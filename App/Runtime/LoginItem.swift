import ServiceManagement

/// The main app's login item. The user turns it on in Settings; nothing registers it by itself.
@MainActor
enum LoginItem {
    static var status: SMAppService.Status {
        SMAppService.mainApp.status
    }

    static func setEnabled(_ on: Bool) throws {
        let service = SMAppService.mainApp
        if on {
            switch service.status {
            case .enabled, .requiresApproval:
                // Already registered; with requiresApproval only the user can finish it in System Settings.
                return
            default:
                try service.register()
            }
        } else {
            switch service.status {
            case .notRegistered, .notFound:
                return
            default:
                try service.unregister()
            }
        }
    }
}
