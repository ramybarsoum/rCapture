import AppKit

/// Native macOS Share Sheet (`NSSharingServicePicker`) supporting AirDrop, Messages, Mail, etc.
/// Uses temporary 0700 hard-link snapshots so sending continues even if the user immediately
/// discards the item from the shelf, and centers the chosen service sheet on screen.
@MainActor
final class NativeShare: NSObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    static let shared = NativeShare()

    private(set) var isOpen = false
    private var picker: NSSharingServicePicker?
    private var safetyTimer: Timer?

    private static let tempFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("rCapture-Sharing", isDirectory: true)

    private lazy var anchor = Self.makeAnchor()
    private lazy var serviceAnchor = Self.makeAnchor()

    private static func makeAnchor() -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.transient, .ignoresCycle, .canJoinAllSpaces]
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        return window
    }

    func show(_ urls: [URL], from cardFrame: NSRect) {
        guard !urls.isEmpty else { return }
        cleanup(olderThan: 3600)
        isOpen = true
        safetyTimer?.invalidate()
        let timer = Timer(timeInterval: 120, repeats: false) { _ in
            MainActor.assumeIsolated { NativeShare.shared.finish() }
        }
        RunLoop.main.add(timer, forMode: .common)
        safetyTimer = timer

        anchor.setFrame(cardFrame, display: false)
        anchor.orderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        let items = urls.map { shareableItem(for: $0) }
        let picker = NSSharingServicePicker(items: items)
        picker.delegate = self
        self.picker = picker
        if let view = anchor.contentView {
            picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        }
    }

    func clearAllSnapshots() {
        cleanup(olderThan: 0)
    }

    private func finish() {
        anchor.orderOut(nil)
        serviceAnchor.orderOut(nil)
        picker = nil
        isOpen = false
        safetyTimer?.invalidate()
        safetyTimer = nil
    }

    private func shareableItem(for url: URL) -> Any {
        if ShelfThumbnails.isNote(url), let link = ShelfNote.cached(url)?.link {
            return link as NSURL
        }
        return hardLinkSnapshot(of: url)
    }

    private func hardLinkSnapshot(of url: URL) -> URL {
        let dir = Self.tempFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let target = dir.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.linkItem(at: url, to: target)
            return target
        } catch {
            try? FileManager.default.removeItem(at: dir)
            return url
        }
    }

    private func cleanup(olderThan age: TimeInterval) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: Self.tempFolder,
            includingPropertiesForKeys: [.creationDateKey]
        ) else { return }
        for entry in entries {
            let made = (try? entry.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            if Date().timeIntervalSince(made) >= age {
                try? fm.removeItem(at: entry)
            }
        }
    }

    // MARK: NSSharingServicePickerDelegate

    nonisolated func sharingServicePicker(
        _ sharingServicePicker: NSSharingServicePicker,
        delegateFor sharingService: NSSharingService
    ) -> NSSharingServiceDelegate? {
        self
    }

    nonisolated func sharingServicePicker(
        _ sharingServicePicker: NSSharingServicePicker,
        didChoose service: NSSharingService?
    ) {
        guard service == nil else { return }
        MainActor.assumeIsolated { finish() }
    }

    // MARK: NSSharingServiceDelegate

    nonisolated func sharingService(
        _ sharingService: NSSharingService,
        sourceWindowForShareItems items: [Any],
        sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>
    ) -> NSWindow? {
        MainActor.assumeIsolated {
            let center = NSPoint(x: anchor.frame.midX, y: anchor.frame.midY)
            if let screen = NSScreen.screens.first(where: { NSMouseInRect(center, $0.frame, false) }) ?? NSScreen.main {
                let area = screen.visibleFrame
                serviceAnchor.setFrame(NSRect(x: area.midX - 1, y: area.midY - 1, width: 2, height: 2), display: false)
            }
            serviceAnchor.orderFront(nil)
            return serviceAnchor
        }
    }

    nonisolated func sharingService(
        _ sharingService: NSSharingService,
        sourceFrameOnScreenForShareItem item: Any
    ) -> NSRect {
        MainActor.assumeIsolated { serviceAnchor.frame }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        MainActor.assumeIsolated { finish() }
    }

    nonisolated func sharingService(
        _ sharingService: NSSharingService,
        didFailToShareItems items: [Any],
        error: Error
    ) {
        MainActor.assumeIsolated { finish() }
    }
}
