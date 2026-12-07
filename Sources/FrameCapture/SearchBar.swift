import AppKit
import SwiftUI

/// Spotlight-style glass capsule search field floating directly below the shelf (`⌃⌥F`).
/// Filters screenshots by OCR text, notes, and links in real time without activating the whole app.
@MainActor
final class SearchBarController: NSObject, NSWindowDelegate {
    private let panel: SearchCapsulePanel
    private let store: ShelfStore

    var onReturn: () -> Void = {}
    var onEnd: () -> Void = {}

    var isShown: Bool { panel.isVisible }

    func contains(screenPoint: NSPoint) -> Bool {
        panel.isVisible && panel.frame.contains(screenPoint)
    }

    init(store: ShelfStore) {
        self.store = store
        self.panel = SearchCapsulePanel()
        super.init()
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.handleEscape() }
        panel.contentView = NSHostingView(rootView: SearchBarField(
            store: store,
            onSubmit: { [weak self] in self?.onReturn() },
            onEscape: { [weak self] in self?.handleEscape() }
        ))
    }

    func show(below dockScreenFrame: NSRect, on screen: NSScreen) {
        let size = NSSize(width: 360, height: 42)
        let y = min(screen.visibleFrame.maxY - size.height - 16, dockScreenFrame.minY - size.height - 10)
        let x = screen.visibleFrame.midX - size.width / 2
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        panel.orderOut(nil)
    }

    private func handleEscape() {
        if store.query.isEmpty {
            onEnd()
        } else {
            store.query = ""
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard panel.isVisible else { return }
        onEnd()
    }
}

private final class SearchCapsulePanel: NSPanel {
    var onEscape: () -> Void = {}

    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape() }
}

private struct SearchBarField: View {
    @Bindable var store: ShelfStore
    let onSubmit: () -> Void
    let onEscape: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("Search screenshots, notes, and links…", text: $store.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .focused($focused)
                .onSubmit(onSubmit)
                .onExitCommand(perform: onEscape)
            if store.isSearching {
                Text("\(store.shownItems.count) of \(store.liveItems.count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Button {
                    store.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassFrame(capsule: true)
        .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
        .padding(2)
        .onAppear { focused = true }
    }
}
