import AppKit

@_silgen_name("CGSMainConnectionID")
private func CGSMainConnectionID() -> Int32

@_silgen_name("CGSCopyManagedDisplaySpaces")
private func CGSCopyManagedDisplaySpaces(_ connection: Int32) -> CFArray

/// Detects whether a display is currently showing a native macOS full-screen Space
/// without requiring Accessibility or Screen Recording permissions.
enum FullScreenGuard {
    private static let fullScreenSpaceType = 4

    static var showShelfOverFullScreen: Bool {
        get { UserDefaults.standard.bool(forKey: "shelfShowOverFullScreen") }
        set { UserDefaults.standard.set(newValue, forKey: "shelfShowOverFullScreen") }
    }

    static func blocksShelf(on screen: NSScreen) -> Bool {
        !showShelfOverFullScreen && isFullScreenActive(on: screen)
    }

    static func isFullScreenActive(on screen: NSScreen) -> Bool {
        guard let displays = CGSCopyManagedDisplaySpaces(CGSMainConnectionID()) as? [[String: Any]],
              !displays.isEmpty else { return false }

        let entry: [String: Any]?
        if displays.count == 1 {
            entry = displays.first
        } else {
            let uuid = displayUUID(for: screen)
            entry = displays.first { ($0["Display Identifier"] as? String) == uuid }
        }
        let current = entry?["Current Space"] as? [String: Any]
        return (current?["type"] as? Int) == fullScreenSpaceType
    }

    private static func displayUUID(for screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }
}
