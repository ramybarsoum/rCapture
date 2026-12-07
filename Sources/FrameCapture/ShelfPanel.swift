import AppKit

/// Borderless, non-activating floating top-edge NSPanel hosting rCapture's Apple-glass shelf.
/// Floats above active apps across Spaces without stealing keyboard focus, and lets clicks
/// pass straight through empty regions outside the glass dock.
final class ShelfPanel: NSPanel {
    var onScroll: ((NSEvent) -> Void)?

    init(content: NSView) {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        ignoresMouseEvents = true
        contentView = content
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, let onScroll {
            onScroll(event)
        } else {
            super.sendEvent(event)
        }
    }

    static func screenUnderPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    func place(on screen: NSScreen? = nil, panelHeight: CGFloat) {
        guard let visible = (screen ?? Self.screenUnderPointer())?.visibleFrame else { return }
        let target = NSRect(
            x: visible.minX,
            y: visible.maxY - panelHeight,
            width: visible.width,
            height: panelHeight
        )
        if frame != target {
            setFrame(target, display: true)
        }
    }
}
