import AppKit
import SwiftUI

enum ShelfCardSize: String, CaseIterable, Identifiable {
    case small = "Small"
    case medium = "Medium"
    case large = "Large"

    var id: Self { self }

    var scale: CGFloat {
        switch self {
        case .small: 0.8
        case .medium: 1.0
        case .large: 1.35
        }
    }

    static var current: ShelfCardSize {
        get { ShelfCardSize(rawValue: UserDefaults.standard.string(forKey: "shelfCardSize") ?? "") ?? .medium }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "shelfCardSize") }
    }
}

enum ShelfCapacity: Int, CaseIterable, Identifiable {
    case fit = 0
    case twentyFive = 25
    case fifty = 50
    case hundred = 100

    var id: Int { rawValue }

    var label: String {
        self == .fit ? "As many as fit" : "\(rawValue) items"
    }

    var limit: Int? {
        self == .fit ? nil : rawValue
    }

    static var current: ShelfCapacity {
        get { ShelfCapacity(rawValue: UserDefaults.standard.integer(forKey: "shelfCapacity")) ?? .twentyFive }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "shelfCapacity") }
    }
}

struct ShelfItem: Identifiable {
    let id: UUID
    var url: URL
    var thumb: NSImage
    var isVideo: Bool
    var isNote: Bool
    var pinned: Bool
    var addedByHand: Bool
    var held: Bool = false
    var flying: Bool = false
    var falling: Bool = false
    var addedAt: Date = Date()

    var title: String { url.deletingPathExtension().lastPathComponent }
}

enum ShelfCornerAction {
    case trash, hide, unpin
}

enum ShelfUndoEntry {
    case restoreDiscarded([(item: ShelfItem, trashedAt: URL?, originalURL: URL)])
    case restorePinState([(id: UUID, wasPinned: Bool)])
    case undoDesktopSave([(original: URL, copiedToDesktop: URL)])
}

/// Unified observable state for rCapture's Apple-glass floating top shelf.
@MainActor
@Observable
final class ShelfStore {
    var items: [ShelfItem] = []
    var revealed = false
    var query = ""
    var selectedIDs: Set<UUID> = []
    var copiedIDs: Set<UUID> = []
    var pressedID: UUID?
    var draggingID: UUID?
    var scrollOffset: CGFloat = 0
    var hitRects: [UUID: CGRect] = [:]
    var dockFrame: CGRect = .zero
    var searchVersion = 0

    // Preferences reflected for SwiftUI reactivity
    var cardSize: ShelfCardSize = ShelfCardSize.current {
        didSet {
            ShelfCardSize.current = cardSize
            onCardSizeChanged?()
        }
    }
    var capacity: ShelfCapacity = ShelfCapacity.current {
        didSet {
            ShelfCapacity.current = capacity
            trimToCapacity()
        }
    }
    var revealOnMenuBarHover: Bool = UserDefaults.standard.object(forKey: "shelfRevealOnHover") as? Bool ?? true {
        didSet { UserDefaults.standard.set(revealOnMenuBarHover, forKey: "shelfRevealOnHover") }
    }
    var revealOnNewCapture: Bool = UserDefaults.standard.object(forKey: "shelfRevealOnNew") as? Bool ?? true {
        didSet { UserDefaults.standard.set(revealOnNewCapture, forKey: "shelfRevealOnNew") }
    }
    var zoomOnHover: Bool = UserDefaults.standard.bool(forKey: "shelfZoomOnHover") {
        didSet { UserDefaults.standard.set(zoomOnHover, forKey: "shelfZoomOnHover") }
    }
    var soundsEnabled: Bool = UserDefaults.standard.object(forKey: "shelfSoundsEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(soundsEnabled, forKey: "shelfSoundsEnabled") }
    }

    let searchIndex: SearchIndex
    @ObservationIgnored private var undoStack: [ShelfUndoEntry] = []
    @ObservationIgnored private var dismissedPaths: Set<String> = []
    @ObservationIgnored private var copyClearTasks: [UUID: Task<Void, Never>] = [:]

    // Callbacks wired by the coordinator / CaptureModel
    @ObservationIgnored var onMarkup: ((URL) -> Void)?
    @ObservationIgnored var onSystemMarkup: ((URL) -> Void)?
    @ObservationIgnored var onTrim: ((URL, CGSize) -> Void)?
    @ObservationIgnored var onEditNote: ((URL) -> Void)?
    @ObservationIgnored var onHold: ((ShelfItem) -> Void)?
    @ObservationIgnored var onHangBack: ((UUID) -> Void)?
    @ObservationIgnored var onCopyTextOCR: ((URL) -> Void)?
    @ObservationIgnored var onCloudShare: ((URL) -> Void)?
    @ObservationIgnored var onCaptureAction: ((CaptureMode) -> Void)?
    @ObservationIgnored var onHideShelf: (() -> Void)?
    @ObservationIgnored var onCardSizeChanged: (() -> Void)?
    @ObservationIgnored var onItemReloaded: ((URL) -> Void)?
    @ObservationIgnored var onFlyNewItem: ((ShelfItem, CGRect) -> Void)?
    @ObservationIgnored var onFallItem: ((ShelfItem, CGRect) -> Void)?
    @ObservationIgnored var onFilesChanged: (() -> Void)?

    private static let pinnedPathsKey = "shelfPinnedPaths"
    private let capturesDirectory: URL

    init(capturesDirectory: URL = URL.applicationSupportDirectory
            .appendingPathComponent("FrameCapture/Captures", isDirectory: true),
         searchIndex: SearchIndex = SearchIndex()) {
        self.capturesDirectory = capturesDirectory.standardizedFileURL
        self.searchIndex = searchIndex
        self.searchIndex.onChange = { [weak self] in
            self?.searchVersion += 1
        }
    }

    var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var liveItems: [ShelfItem] {
        items.filter { !$0.falling }
    }

    var shownItems: [ShelfItem] {
        _ = searchVersion
        let live = liveItems
        let words = SearchIndex.words(from: query)
        guard !words.isEmpty else { return live }
        return live.filter { searchIndex.matches($0.url, words: words) }
    }

    var pinnedItems: [ShelfItem] {
        shownItems.filter(\.pinned)
    }

    var looseItems: [ShelfItem] {
        shownItems.filter { !$0.pinned }
    }

    var selectedItems: [ShelfItem] {
        liveItems.filter { selectedIDs.contains($0.id) }
    }

    var canUndo: Bool { !undoStack.isEmpty }

    // MARK: Loading & Ingesting

    func loadInitialItems() {
        let fm = FileManager.default
        let pinnedSaved = Set(UserDefaults.standard.stringArray(forKey: Self.pinnedPathsKey) ?? [])
        var candidateURLs: [URL] = []

        for dir in [capturesDirectory, ScreenshotInbox.folder, NoteFolder.url] {
            if let entries = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey, .creationDateKey],
                options: [.skipsHiddenFiles]
            ) {
                candidateURLs.append(contentsOf: entries)
            }
        }
        // Also restore pinned external files (e.g. hung from Finder)
        for path in pinnedSaved where fm.fileExists(atPath: path) {
            candidateURLs.append(URL(fileURLWithPath: path))
        }

        // Deduplicate & sort oldest → newest (newest on the right, or newest first — we keep newest on the right after pinned)
        var seen = Set<String>()
        let unique = candidateURLs.filter { url in
            let std = url.standardizedFileURL
            guard !dismissedPaths.contains(std.path), seen.insert(std.path).inserted else { return false }
            let ext = std.pathExtension.lowercased()
            return ShelfThumbnails.imageExtensions.contains(ext)
                || ShelfThumbnails.videoExtensions.contains(ext)
                || ShelfThumbnails.noteExtensions.contains(ext)
        }.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return da < db
        }

        let maxCount = capacity.limit ?? 25
        let pinnedURLs = unique.filter { pinnedSaved.contains($0.standardizedFileURL.path) }
        let looseURLs = Array(unique.filter { !pinnedSaved.contains($0.standardizedFileURL.path) }.suffix(maxCount))

        var loaded: [ShelfItem] = []
        for url in pinnedURLs + looseURLs {
            if let item = makeItem(for: url, pinned: pinnedSaved.contains(url.standardizedFileURL.path), byHand: !isOwnedByApp(url)) {
                loaded.append(item)
            }
        }
        items = loaded
        syncSearchIndex()
    }

    @discardableResult
    func ingest(url: URL,
                pinned: Bool = false,
                byHand: Bool = false,
                captureRect: CGRect? = nil,
                playSound: Bool = true) -> ShelfItem? {
        let std = url.standardizedFileURL
        dismissedPaths.remove(std.path)

        if let existingIndex = items.firstIndex(where: { $0.url.standardizedFileURL == std }) {
            reloadThumbnail(at: std)
            if pinned && !items[existingIndex].pinned {
                pin([items[existingIndex].id])
            }
            return items[existingIndex]
        }

        guard var item = makeItem(for: std, pinned: pinned, byHand: byHand) else { return nil }
        let flightRect = captureRect ?? CaptureFlight.screenCaptureRect(of: std)
        if flightRect != nil && (revealed || revealOnNewCapture || pinned)
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            item.flying = true
        }

        if pinned {
            let insertAt = items.lastIndex(where: \.pinned).map { $0 + 1 } ?? 0
            items.insert(item, at: insertAt)
            persistPinnedPaths()
        } else {
            items.append(item)
        }

        trimToCapacity()
        syncSearchIndex()

        if playSound && soundsEnabled {
            playSubtleSound()
        }

        if let rect = flightRect, item.flying {
            onFlyNewItem?(item, rect)
        }
        return item
    }

    func finishFlight(for id: UUID) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].flying = false
        }
    }

    func reloadThumbnail(at url: URL) {
        let std = url.standardizedFileURL
        if ShelfThumbnails.isNote(std) {
            ShelfNote.reload(std)
        }
        if let idx = items.firstIndex(where: { $0.url.standardizedFileURL == std }) {
            if !items[idx].isNote, let thumb = ShelfThumbnails.makeThumbnail(for: std) {
                items[idx].thumb = thumb
            }
        }
        syncSearchIndex()
        onItemReloaded?(std)
    }

    func pruneMissingFiles() {
        let before = items.count
        items.removeAll { !FileManager.default.fileExists(atPath: $0.url.path) }
        if items.count != before {
            selectedIDs = selectedIDs.filter { id in items.contains { $0.id == id } }
            HeldWindowController.forgetMissing(liveIDs: Set(items.map(\.id)))
            persistPinnedPaths()
            syncSearchIndex()
            onFilesChanged?()
        }
    }

    // MARK: Selection

    func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    func clearSelection() {
        if !selectedIDs.isEmpty {
            selectedIDs.removeAll()
        }
    }

    // MARK: Actions

    func copy(_ ids: [UUID]) {
        let targets = ids.compactMap { id in items.first { $0.id == id } }
        guard !targets.isEmpty else { return }

        if targets.count == 1, let single = targets.first {
            do {
                if single.isNote {
                    if single.url.pathExtension.lowercased() == "rtf",
                       let data = try? Data(contentsOf: single.url),
                       let rich = NSAttributedString(rtf: data, documentAttributes: nil) {
                        try CaptureClipboard.copyText(rich.string, rtf: data)
                    } else if let note = ShelfNote.cached(single.url) {
                        try CaptureClipboard.copyText(note.rawText)
                    }
                } else if single.isVideo {
                    try CaptureClipboard.copyFiles([single.url])
                } else {
                    try CaptureClipboard.copyImage(at: single.url)
                }
                markCopied([single.id])
            } catch {
                NSSound.beep()
            }
        } else {
            do {
                try CaptureClipboard.copyFiles(targets.map(\.url))
                markCopied(targets.map(\.id))
            } catch {
                NSSound.beep()
            }
        }
    }

    func copyPaths(_ ids: [UUID]) {
        let urls = ids.compactMap { id in items.first { $0.id == id }?.url }
        guard !urls.isEmpty else { return }
        if (try? CaptureClipboard.copyTerminalPaths(urls)) != nil {
            markCopied(ids)
        }
    }

    func open(_ ids: [UUID]) {
        let targets = ids.compactMap { id in items.first { $0.id == id } }
        for item in targets {
            if item.isNote, let link = ShelfNote.cached(item.url)?.link {
                NSWorkspace.shared.open(link)
            } else {
                NSWorkspace.shared.open(item.url)
            }
        }
    }

    func openFile(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        NSWorkspace.shared.open(item.url)
    }

    func openLink(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }),
              let link = ShelfNote.cached(item.url)?.link else { return }
        NSWorkspace.shared.open(link)
    }

    func revealInFinder(_ ids: [UUID]) {
        let urls = ids.compactMap { id in items.first { $0.id == id }?.url }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func quickLook(_ id: UUID) {
        let list = shownItems
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        QuickLookController.shared.show(list.map(\.url), at: index)
    }

    func primaryEdit(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        if item.isVideo {
            onTrim?(item.url, item.thumb.size)
        } else if item.isNote {
            onEditNote?(item.url)
        } else {
            onMarkup?(item.url)
        }
    }

    func systemMarkup(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }), !item.isVideo, !item.isNote else { return }
        onSystemMarkup?(item.url)
    }

    func hold(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }), !items[idx].isVideo else { return }
        items[idx].held = true
        onHold?(items[idx])
    }

    func markHeld(_ id: UUID, held: Bool) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].held = held
        }
    }

    // MARK: Pin / Unpin

    func pin(_ ids: [UUID], recordUndo: Bool = true) {
        var changes: [(UUID, Bool)] = []
        for id in ids {
            guard let idx = items.firstIndex(where: { $0.id == id }), !items[idx].pinned else { continue }
            changes.append((id, false))
            var item = items.remove(at: idx)
            item.pinned = true
            let insertAt = items.lastIndex(where: \.pinned).map { $0 + 1 } ?? 0
            items.insert(item, at: insertAt)
        }
        guard !changes.isEmpty else { return }
        if recordUndo { undoStack.append(.restorePinState(changes)) }
        persistPinnedPaths()
    }

    func unpin(_ ids: [UUID], recordUndo: Bool = true) {
        var changes: [(UUID, Bool)] = []
        for id in ids {
            guard let idx = items.firstIndex(where: { $0.id == id }), items[idx].pinned else { continue }
            changes.append((id, true))
            var item = items.remove(at: idx)
            item.pinned = false
            items.append(item)
        }
        guard !changes.isEmpty else { return }
        if recordUndo { undoStack.append(.restorePinState(changes)) }
        persistPinnedPaths()
    }

    // MARK: Corner & Discard / Trash / Bulk Actions

    func isOwnedByApp(_ url: URL) -> Bool {
        let dir = url.deletingLastPathComponent().standardizedFileURL.path
        return dir == capturesDirectory.path
            || dir == ScreenshotInbox.folder.standardizedFileURL.path
            || dir == NoteFolder.url.standardizedFileURL.path
    }

    func cornerAction(for id: UUID) -> ShelfCornerAction {
        guard let item = items.first(where: { $0.id == id }) else { return .hide }
        if item.pinned { return .unpin }
        return isOwnedByApp(item.url) ? .trash : .hide
    }

    func pressCorner(_ id: UUID) {
        switch cornerAction(for: id) {
        case .unpin:
            unpin([id])
        case .trash:
            trash([id])
        case .hide:
            discard([id], moveToTrash: false)
        }
    }

    func discard(_ ids: [UUID], moveToTrash: Bool = false) {
        let targets = ids.compactMap { id in items.first { $0.id == id } }
        guard !targets.isEmpty else { return }

        var undoRecords: [(ShelfItem, URL?, URL)] = []
        for item in targets {
            let shouldTrash = moveToTrash && isOwnedByApp(item.url)
            var trashedLocation: URL?
            if shouldTrash {
                var result: NSURL?
                try? FileManager.default.trashItem(at: item.url, resultingItemURL: &result)
                trashedLocation = result as URL?
            } else {
                dismissedPaths.insert(item.url.standardizedFileURL.path)
            }
            if let rect = hitRects[item.id] {
                onFallItem?(item, rect)
            }
            undoRecords.append((item, trashedLocation, item.url))
            selectedIDs.remove(item.id)
            items.removeAll { $0.id == item.id }
        }

        if !undoRecords.isEmpty {
            undoStack.append(.restoreDiscarded(undoRecords))
        }
        HeldWindowController.forgetMissing(liveIDs: Set(items.map(\.id)))
        persistPinnedPaths()
        syncSearchIndex()
        onFilesChanged?()
    }

    func trash(_ ids: [UUID]) {
        let targets = ids.compactMap { id in items.first { $0.id == id } }
        guard !targets.isEmpty else { return }
        var undoRecords: [(ShelfItem, URL?, URL)] = []

        for item in targets {
            var result: NSURL?
            try? FileManager.default.trashItem(at: item.url, resultingItemURL: &result)
            if let rect = hitRects[item.id] {
                onFallItem?(item, rect)
            }
            undoRecords.append((item, result as URL?, item.url))
            selectedIDs.remove(item.id)
            items.removeAll { $0.id == item.id }
        }

        if !undoRecords.isEmpty {
            undoStack.append(.restoreDiscarded(undoRecords))
        }
        HeldWindowController.forgetMissing(liveIDs: Set(items.map(\.id)))
        persistPinnedPaths()
        syncSearchIndex()
        onFilesChanged?()
    }

    func takeDownAll() {
        let loose = items.filter { !$0.pinned && !$0.held }.map(\.id)
        discard(loose, moveToTrash: false)
    }

    func neighbours(of id: UUID, toTheLeft: Bool) -> [UUID] {
        let visible = shownItems
        guard let idx = visible.firstIndex(where: { $0.id == id }) else { return [] }
        let slice = toTheLeft ? visible[..<idx] : visible[(idx + 1)...]
        return slice.filter { !$0.pinned && !$0.held }.map(\.id)
    }

    func takeDownSide(of id: UUID, toTheLeft: Bool) {
        let targets = neighbours(of: id, toTheLeft: toTheLeft)
        discard(targets, moveToTrash: false)
    }

    func saveToDesktop(_ ids: [UUID]) {
        let desktop = FolderWatcher.desktopURL
        let fm = FileManager.default
        var savedPairs: [(URL, URL)] = []

        for id in ids {
            guard let item = items.first(where: { $0.id == id }) else { continue }
            var dest = desktop.appendingPathComponent(item.url.lastPathComponent)
            var n = 2
            let base = item.url.deletingPathExtension().lastPathComponent
            let ext = item.url.pathExtension
            while fm.fileExists(atPath: dest.path) {
                dest = desktop.appendingPathComponent("\(base) \(n).\(ext)")
                n += 1
            }
            if (try? fm.copyItem(at: item.url, to: dest)) != nil {
                savedPairs.append((item.url, dest))
            }
        }
        if !savedPairs.isEmpty {
            undoStack.append(.undoDesktopSave(savedPairs))
            markCopied(ids)
        }
    }

    // MARK: Undo (⌘Z)

    func undo() {
        guard let last = undoStack.popLast() else { return }
        switch last {
        case .restoreDiscarded(let records):
            for record in records {
                if let trashed = record.trashedAt, FileManager.default.fileExists(atPath: trashed.path) {
                    try? FileManager.default.moveItem(at: trashed, to: record.originalURL)
                }
                dismissedPaths.remove(record.originalURL.standardizedFileURL.path)
                var restored = record.item
                restored.falling = false
                restored.flying = false
                if restored.pinned {
                    let insertAt = items.lastIndex(where: \.pinned).map { $0 + 1 } ?? 0
                    items.insert(restored, at: insertAt)
                } else {
                    items.append(restored)
                }
            }
            persistPinnedPaths()
            syncSearchIndex()
            onFilesChanged?()

        case .restorePinState(let changes):
            for (id, wasPinned) in changes {
                if wasPinned {
                    pin([id], recordUndo: false)
                } else {
                    unpin([id], recordUndo: false)
                }
            }

        case .undoDesktopSave(let pairs):
            for (_, desktopFile) in pairs {
                try? FileManager.default.removeItem(at: desktopFile)
            }
        }
    }

    // MARK: Helpers

    private func makeItem(for url: URL, pinned: Bool, byHand: Bool) -> ShelfItem? {
        let std = url.standardizedFileURL
        let isNote = ShelfThumbnails.isNote(std)
        let isVideo = ShelfThumbnails.isVideo(std)

        let thumb: NSImage
        if isNote {
            guard ShelfNote.cached(std) != nil else { return nil }
            thumb = NSImage(size: NSSize(width: 220, height: 156))
        } else {
            guard let img = ShelfThumbnails.makeThumbnail(for: std) else { return nil }
            thumb = img
        }

        return ShelfItem(
            id: UUID(),
            url: std,
            thumb: thumb,
            isVideo: isVideo,
            isNote: isNote,
            pinned: pinned,
            addedByHand: byHand
        )
    }

    private func trimToCapacity() {
        guard let maxLoose = capacity.limit else { return }
        var looseCount = items.filter { !$0.pinned }.count
        while looseCount > maxLoose {
            guard let idx = items.firstIndex(where: { !$0.pinned && !$0.held }) else { break }
            items.remove(at: idx)
            looseCount -= 1
        }
    }

    private func syncSearchIndex() {
        searchIndex.update(items.map(\.url))
    }

    private func persistPinnedPaths() {
        let paths = items.filter(\.pinned).map { $0.url.standardizedFileURL.path }
        UserDefaults.standard.set(paths, forKey: Self.pinnedPathsKey)
    }

    private func markCopied(_ ids: [UUID]) {
        for id in ids {
            copiedIDs.insert(id)
            copyClearTasks[id]?.cancel()
            copyClearTasks[id] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
                self?.copiedIDs.remove(id)
            }
        }
    }

    private func playSubtleSound() {
        NSSound(named: NSSound.Name("Tink"))?.play()
    }
}
