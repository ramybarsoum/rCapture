import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Opens macOS's native System Markup extension (`com.apple.MarkupUI.Markup`) centered on screen
/// and writes the lossless re-encoded result back to disk so it stays compatible with rCapture's
/// shelf and Markup Studio.
@MainActor
final class SystemMarkupBridge: NSObject, NSSharingServiceDelegate {
    static let shared = SystemMarkupBridge()

    var onSaved: @MainActor (URL) -> Void = { _ in }

    private var editingURL: URL?
    private var onSingleCompletion: (@MainActor (URL) -> Void)?
    private static let serviceName = NSSharingService.Name("com.apple.MarkupUI.Markup")

    private var tidyingTimer: Timer?
    private var centered = false

    private lazy var anchor: NSWindow = {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.transient, .ignoresCycle]
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        return window
    }()

    func edit(_ url: URL, onComplete: (@MainActor (URL) -> Void)? = nil) {
        guard let service = NSSharingService(named: Self.serviceName),
              service.canPerform(withItems: [url]) else {
            NSWorkspace.shared.open(url)
            return
        }
        editingURL = url
        onSingleCompletion = onComplete
        service.delegate = self
        placeAnchor()
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: [url])
    }

    private func placeAnchor() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        anchor.setFrame(area.insetBy(dx: area.width * 0.1, dy: area.height * 0.1), display: false)
        anchor.orderFront(nil)
        tidyRemoteEditor()
    }

    private func tidyRemoteEditor() {
        tidyingTimer?.invalidate()
        centered = false
        let start = Date()
        var shown = false
        var gone: Date?
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let editor = NSApp.windows.first(where: { $0.isVisible && $0.className.contains("RemoteWindow") }) else {
                    guard shown || Date().timeIntervalSince(start) > 10 else { return }
                    self.anchor.orderOut(nil)
                    let since = gone ?? Date()
                    gone = since
                    if Date().timeIntervalSince(since) > 0.5 {
                        self.tidyingTimer?.invalidate()
                        self.tidyingTimer = nil
                    }
                    return
                }
                shown = true
                gone = nil
                if !self.centered, let area = editor.screen?.visibleFrame {
                    self.centered = true
                    editor.setFrameOrigin(NSPoint(
                        x: (area.midX - editor.frame.width / 2).rounded(),
                        y: (area.midY - editor.frame.height / 2).rounded()
                    ))
                }
                for window in NSApp.windows where window.isVisible {
                    if window.className.contains("BlurWindow"), window.frame != editor.frame {
                        window.setFrame(editor.frame, display: true)
                    } else if window.className.contains("ShadowWindow"), window.alphaValue > 0 {
                        window.alphaValue = 0
                    }
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tidyingTimer = timer
    }

    // MARK: NSSharingServiceDelegate

    nonisolated func sharingService(
        _ sharingService: NSSharingService,
        sourceWindowForShareItems items: [Any],
        sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>
    ) -> NSWindow? {
        MainActor.assumeIsolated { anchor }
    }

    nonisolated func sharingService(
        _ sharingService: NSSharingService,
        sourceFrameOnScreenForShareItem item: Any
    ) -> NSRect {
        MainActor.assumeIsolated { anchor.frame }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        nonisolated(unsafe) let sharedItems = items
        MainActor.assumeIsolated { self.handleResult(sharedItems) }
    }

    nonisolated func sharingService(
        _ sharingService: NSSharingService,
        didFailToShareItems items: [Any],
        error: Error
    ) {
        MainActor.assumeIsolated {
            self.editingURL = nil
            self.onSingleCompletion = nil
        }
    }

    private func handleResult(_ items: [Any]) {
        guard let target = editingURL, let item = items.first else { return }
        let completion = onSingleCompletion
        editingURL = nil
        onSingleCompletion = nil

        let finish: @MainActor @Sendable (URL) -> Void = { [weak self] savedURL in
            self?.onSaved(savedURL)
            completion?(savedURL)
        }

        switch item {
        case let url as URL:
            write(from: url, to: target, completion: finish)
        case let image as NSImage:
            let data = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
                .flatMap { Self.encode($0, like: target) }
            write(data: data, to: target, completion: finish)
        case let provider as NSItemProvider:
            load(provider, into: target, completion: finish)
        default:
            break
        }
    }

    private func load(_ provider: NSItemProvider, into target: URL, completion: @escaping @MainActor @Sendable (URL) -> Void) {
        let types = provider.registeredTypeIdentifiers
        if types.contains(UTType.fileURL.identifier) {
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.write(from: url, to: target, completion: completion)
                    }
                }
            }
            return
        }
        let original = UTType(filenameExtension: target.pathExtension)?.identifier
        let imageType = types.first { $0 == original }
            ?? types.first { UTType($0)?.conforms(to: .image) == true }
        guard let imageType else { return }
        provider.loadDataRepresentation(forTypeIdentifier: imageType) { [weak self] data, _ in
            let encoded = data.map { Self.reencode($0, like: target) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.write(data: encoded, to: target, completion: completion)
                }
            }
        }
    }

    private func write(from source: URL, to target: URL, completion: @escaping @MainActor @Sendable (URL) -> Void) {
        if source.standardizedFileURL == target.standardizedFileURL {
            completion(target)
        } else {
            let encoded = (try? Data(contentsOf: source)).map { Self.reencode($0, like: target) }
            write(data: encoded, to: target, completion: completion)
        }
    }

    private func write(data: Data?, to target: URL, completion: @escaping @MainActor @Sendable (URL) -> Void) {
        guard let data else { return }
        do {
            try data.write(to: target, options: .atomic)
            completion(target)
        } catch {
            NSSound.beep()
        }
    }

    nonisolated private static func reencode(_ data: Data, like target: URL) -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let result = encodeDestination(like: target, { CGImageDestinationAddImageFromSource($0, source, 0, nil) })
        else { return data }
        return result
    }

    nonisolated private static func encode(_ image: CGImage, like target: URL) -> Data? {
        encodeDestination(like: target) { CGImageDestinationAddImage($0, image, nil) }
    }

    nonisolated private static func encodeDestination(like target: URL, _ write: (CGImageDestination) -> Void) -> Data? {
        let type = (UTType(filenameExtension: target.pathExtension) ?? .png).identifier as CFString
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else { return nil }
        write(destination)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
