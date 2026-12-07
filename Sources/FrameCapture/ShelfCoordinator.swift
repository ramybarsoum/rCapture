import AppKit
import Carbon
import ServiceManagement
import SwiftUI

/// Orchestrates rCapture's Apple-glass top shelf, menu-bar hover detection, global hotkeys,
/// SearchBar (`⌃⌥F`), HoverZoom, HeldWindow, ClipboardWatcher, ScreenshotInbox, FolderWatchers,
/// and Finder Services ("Hang on rCapture").
@MainActor
final class ShelfCoordinator: NSObject {
    let store: ShelfStore
    private let panel: ShelfPanel
    private let searchBar: SearchBarController
    private let hoverZoom = HoverZoomController()
    private var clipboardWatcher: ClipboardWatcher?

    private var watchers: [FolderWatcher] = []
    private var pointerTimer: Timer?
    private var toggleHotKey: ShelfHotKey?
    private var searchHotKey: ShelfHotKey?
    private var undoHotKey: ShelfHotKey?
    private var hoverKeyMonitor: Any?
    private var outsideGlobalClickMonitor: Any?
    private var outsideLocalClickMonitor: Any?

    private var menuBarHoverSince: Date?
    private var pointerLeftShelfSince: Date?
    private var pinnedOpenByHotKey = false
    private var suppressHoverUntilLeaveMenuBar = false
    private var activeScreen: NSScreen?
    private var started = false

    private(set) var toggleShortcutUnavailable = false
    private(set) var searchShortcutUnavailable = false

    private static let hoverTriggerDelay: TimeInterval = 0.16
    private static let hideGraceDelay: TimeInterval = 0.28

    init(capturesDirectory: URL) {
        self.store = ShelfStore(capturesDirectory: capturesDirectory)
        let host = NSHostingView(rootView: ShelfView(store: store))
        self.panel = ShelfPanel(content: host)
        self.searchBar = SearchBarController(store: store)
        super.init()

        self.clipboardWatcher = ClipboardWatcher { [weak self] url in
            self?.handleIncomingItem(url: url, captureRect: nil)
        }

        configureCallbacks()
        store.loadInitialItems()
    }

    /// Starts global hotkeys, folder/clipboard watchers, pointer tracking, and Finder Services
    /// once NSApplication has finished launching.
    func start() {
        guard !started else {
            if toggleShortcutUnavailable || searchShortcutUnavailable {
                registerHotKeys()
            }
            return
        }
        started = true
        registerHotKeys()
        setupWatchers()
        startPointerLoop()
        clipboardWatcher?.syncRunningState()

        if ScreenshotInbox.isEnabled {
            ScreenshotInbox.apply()
        }

        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
    }

    // MARK: Public Control

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                NSSound.beep()
            }
        }
    }

    func toggleShelf() {
        if store.revealed {
            hideShelf()
        } else {
            pinnedOpenByHotKey = true
            showShelf(on: ShelfPanel.screenUnderPointer())
        }
    }

    func showShelf(on screen: NSScreen? = nil) {
        let target = screen ?? ShelfPanel.screenUnderPointer()
        if let target, FullScreenGuard.blocksShelf(on: target) && !pinnedOpenByHotKey {
            return
        }
        activeScreen = target
        panel.place(on: target, panelHeight: ShelfLayout.panelHeight(for: store.cardSize))
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        store.revealed = true
        installHoverShortcutsIfNeeded()
    }

    func hideShelf() {
        pinnedOpenByHotKey = false
        suppressHoverUntilLeaveMenuBar = true
        if searchBar.isShown {
            searchBar.hide()
            store.query = ""
        }
        hoverZoom.hide()
        store.clearSelection()
        store.revealed = false
        panel.ignoresMouseEvents = true
        removeHoverShortcuts()
    }

    func openSearch() {
        pinnedOpenByHotKey = true
        let screen = ShelfPanel.screenUnderPointer() ?? NSScreen.main
        showShelf(on: screen)
        guard let screen else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else { return }
            let dockRect = self.dockScreenFrame(on: screen)
            self.searchBar.show(below: dockRect, on: screen)
        }
    }

    func handleIncomingItem(url: URL, captureRect: CGRect? = nil, pinned: Bool = false, byHand: Bool = false) {
        let item = store.ingest(url: url, pinned: pinned, byHand: byHand, captureRect: captureRect)
        guard item != nil else { return }

        if store.revealOnNewCapture || pinned {
            let screen = ShelfPanel.screenUnderPointer()
            if let screen, !FullScreenGuard.blocksShelf(on: screen) {
                showShelf(on: screen)
                // Auto-hide after a brief glance unless hovered or pinned open
                pointerLeftShelfSince = Date().addingTimeInterval(2.4)
            }
        }
    }

    func refreshHotKeys() {
        registerHotKeys()
    }

    func refreshClipboardWatcher() {
        clipboardWatcher?.syncRunningState()
    }

    func refreshWatchers() {
        setupWatchers()
    }

    func setScreenshotInboxEnabled(_ enabled: Bool) {
        ScreenshotInbox.isEnabled = enabled
        if enabled {
            ScreenshotInbox.apply()
        } else {
            ScreenshotInbox.restore()
        }
        setupWatchers()
    }

    func shutdown() {
        pointerTimer?.invalidate()
        pointerTimer = nil
        clipboardWatcher?.stop()
        watchers.forEach { $0.stop() }
        watchers.removeAll()
        toggleHotKey?.unregister()
        searchHotKey?.unregister()
        undoHotKey?.unregister()
        removeHoverShortcuts()
        NativeShare.shared.clearAllSnapshots()
        if ScreenshotInbox.isApplied {
            ScreenshotInbox.restore()
        }
    }

    // MARK: Finder Service ("Hang on rCapture")

    @objc func hangOnLine(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else {
            return
        }
        var hungAny = false
        for url in urls {
            if ShelfThumbnails.isImage(url) || ShelfThumbnails.isVideo(url) {
                handleIncomingItem(url: url, pinned: true, byHand: true)
                hungAny = true
            } else if NoteFolder.isTextFile(url), let adopted = NoteFolder.adopt(url) {
                handleIncomingItem(url: adopted, pinned: true, byHand: true)
                hungAny = true
            }
        }
        if hungAny {
            pinnedOpenByHotKey = true
            showShelf(on: ShelfPanel.screenUnderPointer())
        }
    }

    // MARK: Internal Setup

    private func configureCallbacks() {
        searchBar.onReturn = { [weak self] in
            guard let self else { return }
            if let newest = self.store.shownItems.last {
                self.store.copy([newest.id])
            }
            self.hideShelf()
        }
        searchBar.onEnd = { [weak self] in
            guard let self else { return }
            self.searchBar.hide()
            self.store.query = ""
            if !self.isPointerOverDock() {
                self.hideShelf()
            }
        }

        store.onEditNote = { url in
            NoteEditorController.shared.edit(url)
        }
        NoteEditorController.shared.onSaved = { [weak self] url in
            self?.store.reloadThumbnail(at: url)
        }

        store.onTrim = { url, size in
            VideoTrimmer.shared.edit(url, previewSize: size)
        }
        VideoTrimmer.shared.onSaved = { [weak self] url in
            self?.store.reloadThumbnail(at: url)
        }

        store.onSystemMarkup = { url in
            SystemMarkupBridge.shared.edit(url)
        }
        SystemMarkupBridge.shared.onSaved = { [weak self] url in
            self?.store.reloadThumbnail(at: url)
        }

        store.onHold = { [weak self] item in
            guard let self else { return }
            HeldWindowController.show(item: item, store: self.store) { [weak self] returnedID in
                self?.store.markHeld(returnedID, held: false)
            }
        }
        store.onHangBack = { id in
            HeldWindowController.hangBack(id)
        }
        store.onHideShelf = { [weak self] in
            self?.hideShelf()
        }
        store.onCardSizeChanged = { [weak self] in
            guard let self, self.store.revealed else { return }
            self.panel.place(on: self.activeScreen, panelHeight: ShelfLayout.panelHeight(for: self.store.cardSize))
        }
        store.onItemReloaded = { url in
            HeldWindowController.reload(url: url)
        }

        store.onFlyNewItem = { [weak self] item, fromRect in
            guard let self else { return }
            let screen = ShelfPanel.screenUnderPointer() ?? NSScreen.main
            guard let screen,
                  let cgImage = item.thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                self.store.finishFlight(for: item.id)
                return
            }
            let targetCardSize = ShelfLayout.cardSize(for: item.thumb.size, cardSize: self.store.cardSize)
            let targetRect = CGRect(
                x: screen.visibleFrame.midX - targetCardSize.width / 2,
                y: screen.visibleFrame.maxY - targetCardSize.height - 20,
                width: targetCardSize.width,
                height: targetCardSize.height
            )
            CaptureFlight.fly(image: cgImage, from: fromRect, to: targetRect, on: screen) { [weak self] in
                self?.store.finishFlight(for: item.id)
            }
        }

        store.onFallItem = { [weak self] item, localHitRect in
            guard let self,
                  let screen = self.activeScreen ?? ShelfPanel.screenUnderPointer(),
                  let cgImage = item.thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let screenRect = self.convertSwiftUIGlobalToScreen(localHitRect)
            CaptureFlight.fall(image: cgImage, from: screenRect, on: screen)
        }
    }

    private func registerHotKeys() {
        toggleHotKey?.unregister()
        toggleHotKey = nil
        toggleShortcutUnavailable = false
        if let shortcut = CustomShortcut.toggleShelf {
            toggleHotKey = ShelfHotKey(shortcut) { [weak self] in
                self?.toggleShelf()
            }
            toggleShortcutUnavailable = (toggleHotKey == nil)
        }

        searchHotKey?.unregister()
        searchHotKey = nil
        searchShortcutUnavailable = false
        if let shortcut = CustomShortcut.searchShelf {
            searchHotKey = ShelfHotKey(shortcut) { [weak self] in
                self?.openSearch()
            }
            searchShortcutUnavailable = (searchHotKey == nil)
        }
    }

    private func setupWatchers() {
        watchers.forEach { $0.stop() }
        watchers.removeAll()

        var seenPaths = Set<String>()
        func addWatcher(folder: URL, anyImage: Bool, recordings: Bool) {
            let path = folder.standardizedFileURL.path
            guard seenPaths.insert(path).inserted else { return }
            let watcher = FolderWatcher(
                folder: folder,
                anyImage: anyImage,
                acceptsRecordings: recordings,
                onNew: { [weak self] url in
                    self?.handleIncomingItem(url: url, captureRect: nil)
                },
                onChange: { [weak self] in
                    self?.store.pruneMissingFiles()
                }
            )
            watcher.start()
            watchers.append(watcher)
        }

        // Always watch rCapture's Inbox folder (if Inbox mode is active)
        if ScreenshotInbox.isEnabled {
            addWatcher(folder: ScreenshotInbox.folder, anyImage: true, recordings: true)
        }

        // Watch up to 3 user-configured folders (e.g. Downloads, Desktop)
        for folder in FolderWatcher.userWatchedFolders.prefix(FolderWatcher.maxWatchedFolders) {
            addWatcher(folder: folder, anyImage: true, recordings: false)
        }
    }

    // MARK: Pointer & Hover Tracking (Low-CPU Idle Loop)

    private func startPointerLoop() {
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickPointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }

    private func tickPointer() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }

        let now = Date()
        let inMenuBarMiddle = isInMenuBarMiddleThird(mouse, on: screen)

        if !store.revealed {
            if !inMenuBarMiddle {
                suppressHoverUntilLeaveMenuBar = false
            }
            guard store.revealOnMenuBarHover,
                  !suppressHoverUntilLeaveMenuBar,
                  !FullScreenGuard.blocksShelf(on: screen),
                  !CardGrabView.isDragging,
                  !NativeShare.shared.isOpen else {
                menuBarHoverSince = nil
                return
            }
            if inMenuBarMiddle {
                if menuBarHoverSince == nil { menuBarHoverSince = now }
                if let since = menuBarHoverSince, now.timeIntervalSince(since) >= Self.hoverTriggerDelay {
                    menuBarHoverSince = nil
                    showShelf(on: screen)
                }
            } else {
                menuBarHoverSince = nil
            }
            return
        }

        // Shelf is revealed: update hit-testing passthrough & HoverZoom
        let dockRect = dockScreenFrame(on: screen)
        let overDock = dockRect.insetBy(dx: -16, dy: -16).contains(mouse)
        let overTopZone = mouse.y >= dockRect.minY - 12 && mouse.x >= dockRect.minX - 24 && mouse.x <= dockRect.maxX + 24

        panel.ignoresMouseEvents = !overDock

        // Hover zoom & hover shortcuts
        if store.zoomOnHover && overDock && !CardGrabView.isDragging && !CardGrabView.isShowingMenu && !QuickLookController.shared.isVisible {
            let hovered = hoveredItem(at: mouse)
            hoverZoom.update(hovered: hovered, on: screen, panelHeight: ShelfLayout.panelHeight(for: store.cardSize))
        } else {
            hoverZoom.hide()
        }

        // Keep shelf open while interacting with search, drag, context menu, Share, or Quick Look
        if overDock || overTopZone || inMenuBarMiddle
            || searchBar.isShown
            || CardGrabView.isDragging
            || CardGrabView.isShowingMenu
            || NativeShare.shared.isOpen
            || QuickLookController.shared.isVisible {
            pointerLeftShelfSince = nil
            return
        }

        if pinnedOpenByHotKey {
            // Clicking outside hides a hotkey-opened shelf if user moves well away
            return
        }

        if pointerLeftShelfSince == nil {
            pointerLeftShelfSince = now
        } else if let leftAt = pointerLeftShelfSince, now.timeIntervalSince(leftAt) >= Self.hideGraceDelay {
            hideShelf()
        }
    }

    private func isInMenuBarMiddleThird(_ point: NSPoint, on screen: NSScreen) -> Bool {
        let menuBarBottom = screen.visibleFrame.maxY
        let inMenuBarY = point.y >= menuBarBottom - 2 && point.y <= screen.frame.maxY + 2
        let third = screen.frame.width / 3
        let inMiddleX = point.x >= screen.frame.minX + third && point.x <= screen.frame.maxX - third
        return inMenuBarY && inMiddleX
    }

    private func isPointerOverDock() -> Bool {
        let mouse = NSEvent.mouseLocation
        guard let screen = activeScreen ?? ShelfPanel.screenUnderPointer() else { return false }
        return dockScreenFrame(on: screen).insetBy(dx: -16, dy: -16).contains(mouse)
    }

    private func dockScreenFrame(on screen: NSScreen) -> NSRect {
        if store.dockFrame != .zero {
            return convertSwiftUIGlobalToScreen(store.dockFrame)
        }
        let h = ShelfLayout.panelHeight(for: store.cardSize)
        return NSRect(x: screen.visibleFrame.minX + 60, y: screen.visibleFrame.maxY - h,
                      width: screen.visibleFrame.width - 120, height: h)
    }

    private func convertSwiftUIGlobalToScreen(_ rect: CGRect) -> NSRect {
        // SwiftUI `.global` inside the panel's hosting view is top-left relative to panel.frame
        let pf = panel.frame
        return NSRect(
            x: pf.minX + rect.minX,
            y: pf.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    private func hoveredItem(at screenPoint: NSPoint) -> ShelfItem? {
        for (id, rect) in store.hitRects {
            if convertSwiftUIGlobalToScreen(rect).contains(screenPoint) {
                return store.items.first { $0.id == id }
            }
        }
        return nil
    }

    // MARK: Hover Keyboard Shortcuts (⌘Z Undo, Space Quick Look, ⌫ Discard)

    private func installHoverShortcutsIfNeeded() {
        guard undoHotKey == nil else { return }
        undoHotKey = ShelfHotKey(CustomShortcut.putBackUndo) { [weak self] in
            guard let self, self.store.revealed, self.isPointerOverDock() else { return }
            self.store.undo()
        }

        if hoverKeyMonitor == nil {
            hoverKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handleHoverKey(event)
                }
            }
        }

        if outsideGlobalClickMonitor == nil {
            outsideGlobalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleOutsideClick(window: nil, locationInWindow: nil)
                }
            }
        }

        if outsideLocalClickMonitor == nil {
            outsideLocalClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                self?.handleOutsideClick(window: event.window, locationInWindow: event.locationInWindow)
                return event
            }
        }
    }

    private func removeHoverShortcuts() {
        undoHotKey?.unregister()
        undoHotKey = nil
        if let monitor = hoverKeyMonitor {
            NSEvent.removeMonitor(monitor)
            hoverKeyMonitor = nil
        }
        if let monitor = outsideGlobalClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideGlobalClickMonitor = nil
        }
        if let monitor = outsideLocalClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideLocalClickMonitor = nil
        }
    }

    private func handleOutsideClick(window: NSWindow?, locationInWindow: NSPoint?) {
        guard store.revealed,
              !CardGrabView.isDragging,
              !CardGrabView.isShowingMenu,
              !NativeShare.shared.isOpen,
              !QuickLookController.shared.isVisible else { return }

        // Keep shelf open when interacting with the shelf panel itself, the search bar, or rCapture's status bar item.
        if let window {
            if window === panel || window.className.contains("StatusBar") { return }
            // Avoid double-toggling when clicking the Library window's Top Shelf toolbar button.
            if window.toolbar != nil, let loc = locationInWindow, loc.y > window.contentLayoutRect.maxY {
                return
            }
        }

        let mouse = NSEvent.mouseLocation
        if isPointerOverDock() || searchBar.contains(screenPoint: mouse) {
            return
        }
        hideShelf()
    }

    private func handleHoverKey(_ event: NSEvent) {
        guard store.revealed, !searchBar.isShown else { return }
        if Int(event.keyCode) == kVK_Escape {
            if !store.selectedIDs.isEmpty {
                store.clearSelection()
            } else {
                hideShelf()
            }
            return
        }
        guard isPointerOverDock() else { return }
        let mouse = NSEvent.mouseLocation
        switch Int(event.keyCode) {
        case kVK_Space:
            if let item = hoveredItem(at: mouse) {
                store.quickLook(item.id)
            }
        case kVK_Delete, kVK_ForwardDelete:
            if !store.selectedIDs.isEmpty {
                store.discard(Array(store.selectedIDs), moveToTrash: true)
            } else if let item = hoveredItem(at: mouse) {
                store.pressCorner(item.id)
            }
        default:
            break
        }
    }
}
