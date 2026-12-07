import AppKit
import SwiftUI

/// Floating Apple-glass "Held" window for keeping a screenshot or selectable note in front
/// of you while working. Supports drag-anywhere, edge/corner resize, scroll/pinch zoom,
/// double-click actual size, Copy (`⌘C`), Markup, Quick Look, and `Esc` to return to shelf.
@MainActor
final class HeldWindowController: NSObject, NSWindowDelegate {
    private static var openWindows: [UUID: HeldWindowController] = [:]

    private let id: UUID
    let url: URL
    private let panel: HeldGlassPanel
    private let naturalSize: NSSize
    private let isNote: Bool
    private let store: ShelfStore
    private let onHangBack: (UUID) -> Void

    static var heldIDs: Set<UUID> { Set(openWindows.keys) }

    static func reload(url: URL) {
        let std = url.standardizedFileURL
        for controller in openWindows.values where controller.url.standardizedFileURL == std {
            controller.refreshContent()
        }
    }

    static func show(item: ShelfItem,
                     store: ShelfStore,
                     onHangBack: @escaping (UUID) -> Void) {
        if let existing = openWindows[item.id] {
            existing.panel.orderFrontRegardless()
            return
        }
        guard let screen = ShelfPanel.screenUnderPointer() else { return }
        let controller = HeldWindowController(item: item, store: store, on: screen, onHangBack: onHangBack)
        openWindows[item.id] = controller
    }

    static func hangBack(_ id: UUID) {
        openWindows[id]?.closeAndHangBack()
    }

    static func hangEverythingBack() {
        for controller in Array(openWindows.values) {
            controller.closeAndHangBack()
        }
    }

    static func forgetMissing(liveIDs: Set<UUID>) {
        for (id, controller) in openWindows where !liveIDs.contains(id) {
            controller.panel.close()
            openWindows.removeValue(forKey: id)
        }
    }

    private init(item: ShelfItem, store: ShelfStore, on screen: NSScreen, onHangBack: @escaping (UUID) -> Void) {
        self.id = item.id
        self.url = item.url
        self.isNote = item.isNote
        self.store = store
        self.onHangBack = onHangBack

        let hiResImage: NSImage?
        if item.isNote {
            hiResImage = nil
            naturalSize = NSSize(width: 360, height: 280)
        } else {
            let maxPx = Int(max(screen.frame.width, screen.frame.height) * screen.backingScaleFactor)
            let img = ShelfThumbnails.makeThumbnail(for: item.url, maxPixels: maxPx, full: true) ?? item.thumb
            hiResImage = img
            let scale = screen.backingScaleFactor
            naturalSize = NSSize(
                width: max(120, img.size.width / scale + GlassFrameMetrics.inset * 2),
                height: max(100, img.size.height / scale + GlassFrameMetrics.inset * 2)
            )
        }

        let panel = HeldGlassPanel()
        self.panel = panel
        super.init()

        panel.delegate = self
        panel.onEscape = { [weak self] in self?.closeAndHangBack() }
        panel.onCopy = { store.copy([item.id]) }
        panel.onZoom = { [weak self] factor, point in self?.zoom(by: factor, around: point) }

        installContentView(image: hiResImage, note: item.isNote ? ShelfNote.cached(item.url) : nil)
        if !item.isNote {
            panel.contentAspectRatio = naturalSize
        }
        panel.minSize = NSSize(width: item.isNote ? 200 : 120, height: 100)
        panel.setFrame(Self.initialFrame(natural: naturalSize, on: screen, offsetIndex: Self.openWindows.count), display: false)
        panel.orderFrontRegardless()
    }

    private func refreshContent() {
        let screen = panel.screen ?? ShelfPanel.screenUnderPointer() ?? NSScreen.main
        if isNote {
            installContentView(image: nil, note: ShelfNote.reload(url))
        } else if let screen {
            let maxPx = Int(max(screen.frame.width, screen.frame.height) * screen.backingScaleFactor)
            let refreshed = ShelfThumbnails.makeThumbnail(for: url, maxPixels: maxPx, full: true)
            installContentView(image: refreshed, note: nil)
        }
    }

    private func installContentView(image: NSImage?, note: ShelfNote?) {
        let itemID = id
        let store = store
        let rootView = HeldCardContent(
            image: image,
            note: note,
            onReturn: { [weak self] in self?.closeAndHangBack() },
            onCopy: { store.copy([itemID]) },
            onMarkup: isNote ? nil : { store.primaryEdit(itemID) },
            onActualSize: { [weak self] in self?.resetToActualSize() }
        )
        panel.contentView = NSHostingView(rootView: rootView)
    }

    private static func initialFrame(natural: NSSize, on screen: NSScreen, offsetIndex: Int) -> NSRect {
        let area = screen.visibleFrame
        let fit = min(1, (area.width * 0.68) / max(1, natural.width), (area.height * 0.68) / max(1, natural.height))
        let w = (natural.width * fit).rounded()
        let h = (natural.height * fit).rounded()
        let cascade = CGFloat(offsetIndex % 8) * 24
        return NSRect(x: area.midX - w / 2 + cascade, y: area.midY - h / 2 - cascade, width: w, height: h)
    }

    private func zoom(by factor: CGFloat, around screenPoint: NSPoint) {
        let current = panel.frame
        let minW = panel.minSize.width
        let maxW = (panel.screen?.visibleFrame.width ?? 1600) * 1.4
        let newW = min(maxW, max(minW, current.width * factor))
        let actualFactor = newW / max(1, current.width)
        let newH = current.height * actualFactor
        let dx = (screenPoint.x - current.minX) * (actualFactor - 1)
        let dy = (screenPoint.y - current.minY) * (actualFactor - 1)
        panel.setFrame(NSRect(x: current.minX - dx, y: current.minY - dy, width: newW, height: newH), display: true)
    }

    private func resetToActualSize() {
        let current = panel.frame
        let cx = current.midX
        let cy = current.midY
        panel.setFrame(
            NSRect(x: cx - naturalSize.width / 2, y: cy - naturalSize.height / 2, width: naturalSize.width, height: naturalSize.height),
            display: true,
            animate: true
        )
    }

    private func closeAndHangBack() {
        let id = self.id
        Self.openWindows.removeValue(forKey: id)
        panel.orderOut(nil)
        onHangBack(id)
    }

    func windowWillClose(_ notification: Notification) {
        Self.openWindows.removeValue(forKey: id)
        onHangBack(id)
    }
}

private final class HeldGlassPanel: NSPanel {
    var onEscape: () -> Void = {}
    var onCopy: () -> Void = {}
    var onZoom: (CGFloat, NSPoint) -> Void = { _, _ in }

    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "c" {
            onCopy()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) || abs(event.scrollingDeltaY) > 0 {
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.005 : event.scrollingDeltaY * 0.04
            if abs(delta) > 0.0005 {
                let factor = max(0.85, min(1.15, 1 + delta))
                onZoom(factor, NSEvent.mouseLocation)
                return
            }
        }
        super.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        let factor = max(0.85, min(1.15, 1 + event.magnification))
        onZoom(factor, NSEvent.mouseLocation)
    }
}

private struct HeldCardContent: View {
    let image: NSImage?
    let note: ShelfNote?
    let onReturn: () -> Void
    let onCopy: () -> Void
    let onMarkup: (() -> Void)?
    let onActualSize: () -> Void

    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let note {
                    selectableNoteBody(note)
                } else if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .onTapGesture(count: 2) { onActualSize() }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: GlassFrameMetrics.innerRadius, style: .continuous))
            .padding(GlassFrameMetrics.inset)
            .glassFrame(cornerRadius: GlassFrameMetrics.radius)

            // Floating hover controls (Return to shelf, Copy, Markup)
            HStack(spacing: 6) {
                if let onMarkup {
                    heldIconButton("pencil.tip", help: "Markup in rCapture Studio", action: onMarkup)
                }
                heldIconButton("doc.on.doc", help: "Copy (⌘C)", action: onCopy)
                heldIconButton("arrow.up.to.line", help: "Return to Shelf (Esc)", action: onReturn)
            }
            .padding(10)
            .opacity(hovering ? 1 : 0)
            .animation(.easeOut(duration: 0.16), value: hovering)
        }
        .onHover { hovering = $0 }
    }

    private func selectableNoteBody(_ note: ShelfNote) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            LinearGradient(
                colors: [Color(red: 0.99, green: 0.80, blue: 0.25), Color(red: 0.96, green: 0.72, blue: 0.16)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(note.title)
                        .font(note.isCode ? .system(size: 13, weight: .bold, design: .monospaced) : .system(size: 15, weight: .bold))
                        .textSelection(.enabled)
                    if !note.body.isEmpty {
                        Text(note.body)
                            .font(note.isCode ? .system(size: 12, design: .monospaced) : .system(size: 13))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(scheme == .dark ? Color(white: 0.14) : Color(red: 0.995, green: 0.99, blue: 0.965))
    }

    private func heldIconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 24, height: 24)
                .glassFrame(circle: true)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
