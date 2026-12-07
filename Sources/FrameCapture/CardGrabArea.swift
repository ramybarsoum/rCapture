import AppKit
import SwiftUI

/// Bridges each shelf card to AppKit gestures and drag-and-drop:
/// - Click: Copy to clipboard
/// - Press & Hold: Open rCapture Markup Studio (images), Edit Note (notes), or Video Trimmer (recordings)
/// - Double Click: Open in Preview / default browser (links)
/// - Force Click: macOS Quick Look
/// - Shift-Click: Multi-select
/// - Drag: Copy into apps, Move into Finder folders, Delete into Trash (or pile drag when multi-selected)
struct CardGrabArea: NSViewRepresentable {
    let item: ShelfItem
    let store: ShelfStore

    func makeNSView(context: Context) -> CardGrabView {
        let view = CardGrabView()
        configure(view)
        return view
    }

    func updateNSView(_ view: CardGrabView, context: Context) {
        configure(view)
    }

    private func configure(_ view: CardGrabView) {
        let id = item.id
        let store = store
        view.url = item.url
        view.dragImage = item.thumb
        view.isHeld = item.held
        view.toolTip = "Click to copy · Hold to edit · Drag anywhere · Shift-click to select"

        view.onSelect = { store.toggleSelection(id) }
        view.onPlainPress = {
            if !store.selectedIDs.contains(id) { store.clearSelection() }
        }
        view.onPlainClick = { store.clearSelection() }
        view.onHangBack = { store.onHangBack?(id) }
        view.onClick = { store.copy([id]) }
        view.onDoubleClick = { store.open([id]) }
        view.onLongPress = { store.primaryEdit(id) }
        view.onForceClick = { store.quickLook(id) }
        view.onDiscard = { store.pressCorner(id) }
        view.onPressChange = { pressed in store.pressedID = pressed ? id : nil }

        let inGroup = { store.selectedIDs.contains(id) && store.selectedIDs.count > 1 }
        view.dragGroup = {
            inGroup() ? store.selectedItems.map { ($0.url, $0.thumb) } : []
        }
        view.onDragStart = { store.draggingID = id }
        view.onDragEnd = {
            store.draggingID = nil
            store.pruneMissingFiles()
        }
        view.onTrash = {
            if inGroup() {
                store.trash(store.selectedItems.map(\.id))
            } else {
                store.trash([id])
            }
        }
        view.menuProvider = { [weak view] in
            if store.selectedIDs.contains(id) && store.selectedIDs.count > 1 {
                return Self.selectionMenu(store.selectedItems, store: store, from: view)
            }
            store.clearSelection()
            return Self.singleMenu(for: item, store: store, from: view)
        }
    }

    private static func singleMenu(for item: ShelfItem, store: ShelfStore, from view: CardGrabView?) -> NSMenu {
        let id = item.id
        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(ActionMenuItem("Copy") { store.copy([id]) })
        menu.addItem(ActionMenuItem("Copy Path") { store.copyPaths([id]) })
        if !item.isVideo && !item.isNote {
            menu.addItem(ActionMenuItem("Copy Text (OCR)") { store.onCopyTextOCR?(item.url) })
        }
        menu.addItem(ActionMenuItem("Open") { store.openFile(id) })
        if item.isNote, ShelfNote.cached(item.url)?.link != nil {
            menu.addItem(ActionMenuItem("Open Link in Browser") { store.openLink(id) })
        }
        menu.addItem(ActionMenuItem("Quick Look") { store.quickLook(id) })

        menu.addItem(.separator())
        if !item.isVideo {
            menu.addItem(ActionMenuItem("Hold on Screen") { store.hold(id) })
        }
        if item.isVideo {
            menu.addItem(ActionMenuItem("Trim Recording…") { store.primaryEdit(id) })
        } else if item.isNote {
            menu.addItem(ActionMenuItem("Edit Note…") { store.primaryEdit(id) })
        } else {
            menu.addItem(ActionMenuItem("Markup in rCapture Studio…") { store.primaryEdit(id) })
            menu.addItem(ActionMenuItem("System Markup…") { store.systemMarkup(id) })
        }
        menu.addItem(ActionMenuItem("Show in Finder") { store.revealInFinder([id]) })

        if let view, let window = view.window {
            menu.addItem(.separator())
            let cardRect = window.convertToScreen(view.convert(view.bounds, to: nil))
            let shareItem = ActionMenuItem("Share…") {
                DispatchQueue.main.async { NativeShare.shared.show([item.url], from: cardRect) }
            }
            shareItem.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
            menu.addItem(shareItem)

            if !item.isNote {
                let cloudItem = ActionMenuItem("Share Cloud Link…") {
                    store.onCloudShare?(item.url)
                }
                cloudItem.image = NSImage(systemSymbolName: "link", accessibilityDescription: nil)
                menu.addItem(cloudItem)
            }
        }

        menu.addItem(.separator())
        if item.pinned {
            menu.addItem(ActionMenuItem("Unpin") { store.unpin([id]) })
        } else {
            menu.addItem(ActionMenuItem("Pin to Left") { store.pin([id]) })
        }
        menu.addItem(ActionMenuItem("Save to Desktop") { store.saveToDesktop([id]) })

        menu.addItem(.separator())
        if store.isOwnedByApp(item.url) {
            menu.addItem(ActionMenuItem("Discard") { store.trash([id]) })
        } else {
            menu.addItem(ActionMenuItem("Remove from Shelf") { store.discard([id], moveToTrash: false) })
            menu.addItem(ActionMenuItem("Move to Trash") { store.trash([id]) })
        }

        let leftItem = ActionMenuItem("Clear Everything to the Left") { store.takeDownSide(of: id, toTheLeft: true) }
        leftItem.isEnabled = !store.neighbours(of: id, toTheLeft: true).isEmpty
        menu.addItem(leftItem)

        let rightItem = ActionMenuItem("Clear Everything to the Right") { store.takeDownSide(of: id, toTheLeft: false) }
        rightItem.isEnabled = !store.neighbours(of: id, toTheLeft: false).isEmpty
        menu.addItem(rightItem)

        return menu
    }

    private static func selectionMenu(_ items: [ShelfItem], store: ShelfStore, from view: CardGrabView?) -> NSMenu {
        let ids = items.map(\.id)
        let menu = NSMenu()
        menu.autoenablesItems = false

        let header = NSMenuItem(title: "\(items.count) selected", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        menu.addItem(ActionMenuItem("Copy") { store.copy(ids) })
        menu.addItem(ActionMenuItem("Copy Paths") { store.copyPaths(ids) })
        menu.addItem(ActionMenuItem("Open") { store.open(ids) })
        menu.addItem(ActionMenuItem("Show in Finder") { store.revealInFinder(ids) })

        if let view, let window = view.window {
            menu.addItem(.separator())
            let cardRect = window.convertToScreen(view.convert(view.bounds, to: nil))
            let shareItem = ActionMenuItem("Share…") {
                DispatchQueue.main.async { NativeShare.shared.show(items.map(\.url), from: cardRect) }
            }
            shareItem.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
            menu.addItem(shareItem)
        }

        menu.addItem(.separator())
        if items.contains(where: { !$0.pinned }) {
            menu.addItem(ActionMenuItem("Pin") { store.pin(ids) })
        }
        if items.contains(where: \.pinned) {
            menu.addItem(ActionMenuItem("Unpin") { store.unpin(ids) })
        }
        menu.addItem(ActionMenuItem("Save to Desktop") { store.saveToDesktop(ids) })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Discard Selected") { store.discard(ids, moveToTrash: true) })
        return menu
    }
}

final class CardGrabView: NSView, NSDraggingSource {
    nonisolated(unsafe) static var isDragging = false
    nonisolated(unsafe) static var isShowingMenu = false

    var url: URL?
    var dragImage: NSImage?
    var dragGroup: () -> [(URL, NSImage)] = { [] }
    var isHeld = false

    var onSelect: () -> Void = {}
    var onPlainPress: () -> Void = {}
    var onPlainClick: () -> Void = {}
    var onHangBack: () -> Void = {}
    var onClick: @MainActor @Sendable () -> Void = {}
    var onDoubleClick: () -> Void = {}
    var onDragStart: () -> Void = {}
    var onDragEnd: @MainActor @Sendable () -> Void = {}
    var onTrash: () -> Void = {}
    var onDiscard: () -> Void = {}
    var onLongPress: () -> Void = {}
    var onForceClick: () -> Void = {}
    var onPressChange: (Bool) -> Void = { _ in }
    var menuProvider: () -> NSMenu = { NSMenu() }

    private var downPoint: NSPoint?
    private var startedDrag = false
    private var holdTimer: Timer?
    private var didLongPress = false
    private var pressedCorner = false
    @MainActor private static var clickTimer: Timer?

    private static let holdDuration: TimeInterval = 0.45
    private static let cornerHitSize: CGFloat = 26

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func isInCorner(_ event: NSEvent) -> Bool {
        let p = convert(event.locationInWindow, from: nil)
        let rect = NSRect(
            x: 0,
            y: isFlipped ? 0 : bounds.height - Self.cornerHitSize,
            width: Self.cornerHitSize,
            height: Self.cornerHitSize
        )
        return rect.contains(p)
    }

    override func mouseDown(with event: NSEvent) {
        Self.clickTimer?.invalidate()
        Self.clickTimer = nil
        pressedCorner = false

        if event.modifierFlags.contains(.shift) {
            downPoint = nil
            endPress()
            if !isHeld { onSelect() }
            return
        }
        onPlainPress()

        if isHeld {
            downPoint = nil
            onHangBack()
            return
        }
        if isInCorner(event) {
            downPoint = nil
            pressedCorner = true
            return
        }
        if event.clickCount == 2 {
            downPoint = nil
            onDoubleClick()
            return
        }

        downPoint = event.locationInWindow
        startedDrag = false
        didLongPress = false
        onPressChange(true)

        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: Self.holdDuration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.downPoint != nil, !self.startedDrag else { return }
                self.didLongPress = true
                self.onPressChange(false)
                self.onLongPress()
            }
        }
    }

    override func pressureChange(with event: NSEvent) {
        guard event.stage == 2, downPoint != nil, !startedDrag, !didLongPress else { return }
        didLongPress = true
        endPress()
        onForceClick()
    }

    private func endPress() {
        holdTimer?.invalidate()
        holdTimer = nil
        onPressChange(false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downPoint, !startedDrag, let url else { return }
        let p = event.locationInWindow
        guard hypot(p.x - start.x, p.y - start.y) > 4, !didLongPress else { return }
        startedDrag = true
        endPress()

        let group = dragGroup()
        let draggingItems: [NSDraggingItem]
        if group.count > 1 {
            let base = fittedImageFrame()
            draggingItems = group.enumerated().map { idx, entry in
                let item = NSDraggingItem(pasteboardWriter: Self.pasteboardWriter(for: entry.0))
                item.setDraggingFrame(base.offsetBy(dx: CGFloat(idx) * 6, dy: CGFloat(-idx) * 6), contents: entry.1)
                return item
            }
        } else {
            let item = NSDraggingItem(pasteboardWriter: Self.pasteboardWriter(for: url))
            item.setDraggingFrame(fittedImageFrame(), contents: dragImage)
            draggingItems = [item]
        }

        let session = beginDraggingSession(with: draggingItems, event: event, source: self)
        if draggingItems.count > 1 { session.draggingFormation = .pile }
        session.animatesToStartingPositionsOnCancelOrFail = true
        Self.isDragging = true
        onDragStart()
    }

    override func mouseUp(with event: NSEvent) {
        endPress()
        if pressedCorner {
            pressedCorner = false
            downPoint = nil
            if isInCorner(event) { onDiscard() }
            return
        }
        if downPoint != nil && !startedDrag && !didLongPress && event.clickCount == 1 {
            onPlainClick()
            Self.clickTimer?.invalidate()
            let copy = onClick
            let timer = Timer(timeInterval: NSEvent.doubleClickInterval, repeats: false) { _ in
                MainActor.assumeIsolated {
                    Self.clickTimer = nil
                    copy()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            Self.clickTimer = timer
        }
        downPoint = nil
        didLongPress = false
    }

    override func rightMouseDown(with event: NSEvent) {
        guard !isHeld else { return }
        Self.clickTimer?.invalidate()
        Self.clickTimer = nil
        endPress()
        Self.isShowingMenu = true
        NSMenu.popUpContextMenu(menuProvider(), with: event, for: self)
        Self.isShowingMenu = false
    }

    private static func pasteboardWriter(for url: URL) -> NSPasteboardWriting {
        guard ShelfThumbnails.isNote(url) else { return url as NSURL }
        let item = NSPasteboardItem()
        if url.pathExtension.lowercased() == "rtf",
           let data = try? Data(contentsOf: url),
           let rich = NSAttributedString(rtf: data, documentAttributes: nil) {
            item.setString(rich.string, forType: .string)
            item.setData(data, forType: .rtf)
        } else if let data = try? Data(contentsOf: url) {
            item.setString(String(decoding: data, as: UTF8.self), forType: .string)
        }
        item.setString(url.absoluteString, forType: .fileURL)
        return item
    }

    private func fittedImageFrame() -> NSRect {
        guard let size = dragImage?.size, size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let w = size.width * scale
        let h = size.height * scale
        return NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    // MARK: NSDraggingSource

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .delete] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        Self.isDragging = false
        startedDrag = false
        downPoint = nil
        if operation.contains(.delete) {
            onDragEnd()
            onTrash()
            return
        }
        onDragEnd()
        if operation.contains(.move) {
            let end = onDragEnd
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { end() }
        }
    }
}

final class ActionMenuItem: NSMenuItem {
    private let actionBlock: () -> Void

    init(_ title: String, keyEquivalent: String = "", handler: @escaping () -> Void) {
        self.actionBlock = handler
        super.init(title: title, action: #selector(trigger), keyEquivalent: keyEquivalent)
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func trigger() { actionBlock() }
}
