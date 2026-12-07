import Foundation

/// Optional macOS Screenshot Inbox integration: redirects native Cmd+Shift+3/4/5 screenshots
/// and recordings to rCapture's inbox folder and disables the 5-second floating thumbnail so
/// captures land on the shelf instantly without cluttering the Desktop.
///
/// Saves prior preferences before modifying them and restores them cleanly on disable or quit.
enum ScreenshotInbox {
    private static let domain = "com.apple.screencapture"
    private static let locationKey = "location"
    private static let screenshotLocationKey = "location-screenshot"
    private static let recordingLocationKey = "location-screenrecording"
    private static let thumbnailKey = "show-thumbnail"
    private static let targetKey = "target"
    private static let screenshotTargetKey = "target-screenshot"
    private static let recordingTargetKey = "target-screenrecording"

    private static let enabledKey = "screenshotInboxEnabled"
    private static let savedKey = "screenshotInboxSavedDefaults"

    static let folder: URL = {
        URL.applicationSupportDirectory
            .appendingPathComponent("FrameCapture/Inbox", isDirectory: true)
    }()

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var isApplied: Bool {
        guard let current = CFPreferencesCopyAppValue(locationKey as CFString, domain as CFString) as? String else { return false }
        return URL(fileURLWithPath: (current as NSString).expandingTildeInPath).standardizedFileURL
            == folder.standardizedFileURL
    }

    static func apply() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var saved = UserDefaults.standard.dictionary(forKey: savedKey) ?? [:]
        // Crash guard: never overwrite the saved backup with rCapture's own folder.
        if !isApplied {
            saved = [:]
            saved["location"] = CFPreferencesCopyAppValue(locationKey as CFString, domain as CFString) as? String
            saved["locationScreenshot"] = CFPreferencesCopyAppValue(screenshotLocationKey as CFString, domain as CFString) as? String
            saved["thumbnail"] = CFPreferencesCopyAppValue(thumbnailKey as CFString, domain as CFString) as? Bool
        }
        if saved["recordingSaved"] == nil {
            saved["locationRecording"] = CFPreferencesCopyAppValue(recordingLocationKey as CFString, domain as CFString) as? String
            saved["recordingSaved"] = true
        }
        if saved["targetSaved"] == nil {
            saved["target"] = CFPreferencesCopyAppValue(targetKey as CFString, domain as CFString) as? String
            saved["targetScreenshot"] = CFPreferencesCopyAppValue(screenshotTargetKey as CFString, domain as CFString) as? String
            saved["targetRecording"] = CFPreferencesCopyAppValue(recordingTargetKey as CFString, domain as CFString) as? String
            saved["targetSaved"] = true
        }
        UserDefaults.standard.set(saved, forKey: savedKey)

        setPref(locationKey, folder.path)
        setPref(screenshotLocationKey, folder.path)
        setPref(recordingLocationKey, folder.path)
        setPref(targetKey, "file")
        setPref(screenshotTargetKey, "file")
        setPref(recordingTargetKey, "file")
        setPref(thumbnailKey, false)
    }

    static func restore() {
        guard isApplied else { return }
        let saved = UserDefaults.standard.dictionary(forKey: savedKey) ?? [:]
        setPref(locationKey, saved["location"])
        setPref(screenshotLocationKey, saved["locationScreenshot"])
        setPref(recordingLocationKey, saved["locationRecording"])
        setPref(targetKey, saved["target"])
        setPref(screenshotTargetKey, saved["targetScreenshot"])
        setPref(recordingTargetKey, saved["targetRecording"])
        setPref(thumbnailKey, saved["thumbnail"])
        UserDefaults.standard.removeObject(forKey: savedKey)
    }

    static func currentSystemScreenshotFolder() -> URL {
        CFPreferencesAppSynchronize(domain as CFString)
        let raw = (CFPreferencesCopyAppValue(screenshotLocationKey as CFString, domain as CFString) as? String)
            ?? (CFPreferencesCopyAppValue(locationKey as CFString, domain as CFString) as? String)
        if let raw, !raw.isEmpty {
            let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                return url
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    private static func setPref(_ key: String, _ value: Any?) {
        CFPreferencesSetAppValue(key as CFString, value as CFPropertyList?, domain as CFString)
        CFPreferencesAppSynchronize(domain as CFString)
    }
}
