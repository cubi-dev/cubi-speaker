import AppKit

/// Calls into the private SkyLight framework, loaded at runtime so a missing symbol only turns a
/// feature off instead of failing the launch.
///
/// Two features use it: putting a window above the lock screen, and telling whether a display
/// shows a full-screen space. Launch with `-SkyLightUnavailable YES` to test the fallbacks.
@MainActor final class SkyLightBridge {
    static let shared = SkyLightBridge()

    private typealias MainConnectionID = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SpaceSetAbsoluteLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias SpaceAddWindowsAndRemoveFromSpaces = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32
    private typealias CopyManagedDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private static let frameworkPath = "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight"
    /// Window level of the space that sits above the lock screen.
    private static let lockScreenLevel: Int32 = 400
    /// `"Current Space"["type"]` of a full-screen space.
    private static let fullScreenSpaceType = 4

    private let mainConnectionID: MainConnectionID?
    private let spaceCreate: SpaceCreate?
    private let spaceSetAbsoluteLevel: SpaceSetAbsoluteLevel?
    private let showSpaces: ShowSpaces?
    private let spaceAddWindows: SpaceAddWindowsAndRemoveFromSpaces?
    private let copyManagedDisplaySpaces: CopyManagedDisplaySpaces?

    private var cachedConnection: Int32?
    /// Created on the first `delegateToLockScreen` call and reused after that.
    private var lockSpace: UInt64?

    var canDelegateToLockScreen: Bool {
        mainConnectionID != nil && spaceCreate != nil && spaceSetAbsoluteLevel != nil
            && showSpaces != nil && spaceAddWindows != nil
    }

    var canDetectFullScreen: Bool {
        mainConnectionID != nil && copyManagedDisplaySpaces != nil
    }

    private init() {
        let disabled = UserDefaults.standard.bool(forKey: "SkyLightUnavailable")
        let handle = disabled ? nil : dlopen(Self.frameworkPath, RTLD_LAZY)
        mainConnectionID = Self.bind(handle, "SLSMainConnectionID")
        spaceCreate = Self.bind(handle, "SLSSpaceCreate")
        spaceSetAbsoluteLevel = Self.bind(handle, "SLSSpaceSetAbsoluteLevel")
        showSpaces = Self.bind(handle, "SLSShowSpaces")
        spaceAddWindows = Self.bind(handle, "SLSSpaceAddWindowsAndRemoveFromSpaces")
        copyManagedDisplaySpaces = Self.bind(handle, "CGSCopyManagedDisplaySpaces")
            ?? Self.bind(handle, "SLSCopyManagedDisplaySpaces")
    }

    /// Creates the level-400 space once, shows it, and moves `window` into it.
    /// The window must already have a window number, so create it with `defer: false`.
    func delegateToLockScreen(_ window: NSWindow) {
        guard canDelegateToLockScreen, window.windowNumber > 0,
              let connection = connection(),
              let spaceCreate, let spaceSetAbsoluteLevel, let showSpaces, let spaceAddWindows
        else { return }

        let space: UInt64
        if let lockSpace {
            space = lockSpace
        } else {
            space = spaceCreate(connection, 1, nil)
            guard space != 0 else { return }
            _ = spaceSetAbsoluteLevel(connection, space, Self.lockScreenLevel)
            _ = showSpaces(connection, [NSNumber(value: space)] as CFArray)
            lockSpace = space
        }
        _ = spaceAddWindows(connection, space, [NSNumber(value: window.windowNumber)] as CFArray, 7)
    }

    func isFullScreenSpaceActive(on screen: NSScreen) -> Bool {
        guard canDetectFullScreen, let connection = connection(), let copyManagedDisplaySpaces,
              let displays = copyManagedDisplaySpaces(connection)?.takeRetainedValue() as? [[String: Any]],
              let displayID = screen.displayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
              let uuidString = CFUUIDCreateString(nil, uuid) as String?
        else { return false }

        func entry(_ identifier: String) -> [String: Any]? {
            displays.first { ($0["Display Identifier"] as? String) == identifier }
        }
        // Displays that share spaces report a single entry named "Main".
        guard let display = entry(uuidString) ?? entry("Main"),
              let current = display["Current Space"] as? [String: Any],
              let type = current["type"] as? Int
        else { return false }
        return type == Self.fullScreenSpaceType
    }

    private func connection() -> Int32? {
        if let cachedConnection { return cachedConnection }
        guard let mainConnectionID else { return nil }
        let connection = mainConnectionID()
        cachedConnection = connection
        return connection
    }

    private static func bind<T>(_ handle: UnsafeMutableRawPointer?, _ name: String) -> T? {
        guard let handle, let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: T.self)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    var isBuiltIn: Bool {
        displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false
    }
}
