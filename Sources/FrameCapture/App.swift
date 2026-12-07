import AppKit
import AVKit
import Quartz
import Sparkle
import SwiftUI

@main
enum FrameCaptureEntry {
    @MainActor static func main() {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--verify-local-workflow" {
            do {
                try verifyLocalWorkflow(at: URL(fileURLWithPath: CommandLine.arguments[2]))
                print("PASS: executable persisted, reopened and decoded a synthetic PNG")
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
            return
        }
        CaptureTheme.registerFonts()
        FrameCaptureApp.main()
    }
}

@MainActor
final class CaptureAppDelegate: NSObject, NSApplicationDelegate {
    let model = CaptureModel()
    let updateReadiness = UpdateReadiness()
    lazy var updates = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: updateReadiness, userDriverDelegate: nil
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.startShelf()
        model.enableShortcuts()
        updates.startUpdater()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.shelf.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard let openLibrary = model.openLibrary else { return true }
        openLibrary()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if !model.unavailableShortcuts.isEmpty {
            model.enableShortcuts()
        }
        model.shelf.start()
    }

    // MARK: QLPreviewPanel Responder Chain

    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            QuickLookController.shared.take(panel)
        }
    }

    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            QuickLookController.shared.release(panel)
        }
    }
}

struct FrameCaptureApp: App {
    @NSApplicationDelegateAdaptor(CaptureAppDelegate.self) private var delegate

    var body: some Scene {
        @Bindable var model = delegate.model
        Window("rCapture", id: "library") {
            LibraryView(model: model)
                .font(CaptureTheme.body)
                .tint(CaptureTheme.accent)
        }
        .defaultSize(width: 980, height: 650)
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton(controller: delegate.updates)
            }
            CommandMenu("Capture") {
                ForEach(CaptureShortcut.allCases) { shortcut in
                    Button(shortcut.title) { model.capture(shortcut.mode) }
                }
                Button("Capture Window") { model.capture(.window) }
                Divider()
                Button("Toggle Top Shelf" + (model.toggleShelfShortcut.map { " (\($0.label))" } ?? "")) {
                    model.shelf.toggleShelf()
                }
                Button("Search Shelf…" + (model.searchShelfShortcut.map { " (\($0.label))" } ?? "")) {
                    model.shelf.openSearch()
                }
            }
        }

        MenuBarExtra {
            if let version = delegate.updateReadiness.version {
                CheckForUpdatesButton(controller: delegate.updates, title: "Install rCapture \(version)…")
                    .disabled(model.activeMode != nil)
                Divider()
            }
            CaptureMenu(model: model)
        } label: {
            Image(systemName: menuBarSymbolName(model: model, updateReadiness: delegate.updateReadiness))
                .accessibilityLabel(delegate.updateReadiness.version == nil ? "rCapture" : "rCapture, update ready")
        }

        Settings {
            SettingsWindowView(model: model, updaterController: delegate.updates)
                .font(CaptureTheme.body)
                .tint(CaptureTheme.accent)
        }
    }

    private func menuBarSymbolName(model: CaptureModel, updateReadiness: UpdateReadiness) -> String {
        if updateReadiness.version != nil {
            return updateReadiness.menuBarSymbol
        }
        if ClipboardWatcher.isAnyEnabled {
            return "rectangle.stack.fill"
        }
        return model.shelf.store.liveItems.isEmpty ? "viewfinder" : "rectangle.stack"
    }
}

@MainActor @Observable
final class CaptureModel {
    @ObservationIgnored @AppStorage("autoCopyScreenshots") var autoCopyScreenshots = true
    @ObservationIgnored @AppStorage("captureCursor") var cursor = false
    @ObservationIgnored @AppStorage("captureMicrophone") var microphone = false
    @ObservationIgnored @AppStorage("captureSystemAudio") var systemAudio = false
    @ObservationIgnored @AppStorage("openLibraryAfterScreenshot") var openLibraryAfterScreenshot = false

    var captureFolder = UserDefaults.standard.url(forKey: "captureFolder") {
        didSet { UserDefaults.standard.set(captureFolder, forKey: "captureFolder") }
    }
    var textDestination = TextCaptureDestination(
        rawValue: UserDefaults.standard.string(forKey: "textCaptureDestination") ?? ""
    ) ?? .clipboard {
        didSet { UserDefaults.standard.set(textDestination.rawValue, forKey: "textCaptureDestination") }
    }

    // Observable mirrors for Clipboard & Inbox toggles
    var watchClipboardImages: Bool = ClipboardWatcher.imagesEnabled {
        didSet {
            ClipboardWatcher.imagesEnabled = watchClipboardImages
            shelf.refreshClipboardWatcher()
        }
    }
    var watchClipboardText: Bool = ClipboardWatcher.textEnabled {
        didSet {
            ClipboardWatcher.textEnabled = watchClipboardText
            shelf.refreshClipboardWatcher()
        }
    }
    var watchClipboardLinks: Bool = ClipboardWatcher.linksEnabled {
        didSet {
            ClipboardWatcher.linksEnabled = watchClipboardLinks
            shelf.refreshClipboardWatcher()
        }
    }
    var handleMacOSScreenshots: Bool = ScreenshotInbox.isEnabled {
        didSet {
            shelf.setScreenshotInboxEnabled(handleMacOSScreenshots)
        }
    }
    var showOverFullScreen: Bool = FullScreenGuard.showShelfOverFullScreen {
        didSet {
            FullScreenGuard.showShelfOverFullScreen = showOverFullScreen
        }
    }
    var watchedFolders: [URL] = FolderWatcher.userWatchedFolders {
        didSet {
            FolderWatcher.userWatchedFolders = watchedFolders
            shelf.refreshWatchers()
        }
    }
    var toggleShelfShortcut: CustomShortcut? = CustomShortcut.toggleShelf {
        didSet {
            CustomShortcut.toggleShelf = toggleShelfShortcut
            shelf.refreshHotKeys()
        }
    }
    var searchShelfShortcut: CustomShortcut? = CustomShortcut.searchShelf {
        didSet {
            CustomShortcut.searchShelf = searchShelfShortcut
            shelf.refreshHotKeys()
        }
    }

    let cloud = CloudModel()
    let shelf: ShelfCoordinator

    @ObservationIgnored private lazy var shortcuts = CaptureShortcuts { [weak self] shortcut in
        self?.capture(shortcut.mode, revealSavedScreenshot: shortcut.revealsScreenshot)
    }
    @ObservationIgnored var openLibrary: (() -> Void)?
    var unavailableShortcuts: [CaptureShortcut] = []

    private let library = CaptureLibrary(directory: URL.applicationSupportDirectory
        .appendingPathComponent("FrameCapture/Captures", isDirectory: true))
    var files: [CaptureFile] = []
    var selection: URL?
    var libraryQuery = ""
    var editVersion = 0
    var activeMode: CaptureMode?
    var status = ""
    var failure: String?
    private var showingPermissionNotice = false
    @ObservationIgnored private let textFeedback = TextCaptureFeedback()

    init() {
        let capturesDir = URL.applicationSupportDirectory
            .appendingPathComponent("FrameCapture/Captures", isDirectory: true)
        self.shelf = ShelfCoordinator(capturesDirectory: capturesDir)
    }

    func startShelf() {
        shelf.store.onMarkup = { [weak self] url in
            self?.openMarkupStudio(for: url)
        }
        shelf.store.onCopyTextOCR = { [weak self] url in
            self?.extractText(CaptureFile(url: url))
        }
        shelf.store.onCloudShare = { [weak self] url in
            guard let self else { return }
            self.refresh()
            self.selection = url.resolvingSymlinksInPath()
            let file = CaptureFile(url: url)
            if self.cloud.authenticated {
                Task {
                    do {
                        let link = try await self.cloud.share(file)
                        try? CaptureClipboard.copyText(link.absoluteString)
                        self.status = "Cloud link copied"
                    } catch {
                        self.failure = error.localizedDescription
                    }
                }
            } else {
                self.openLibrary?()
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        shelf.store.onCaptureAction = { [weak self] mode in
            self?.shelf.hideShelf()
            self?.capture(mode)
        }
        shelf.store.onFilesChanged = { [weak self] in
            self?.refresh()
        }
        let previousReloaded = shelf.store.onItemReloaded
        shelf.store.onItemReloaded = { [weak self] url in
            previousReloaded?(url)
            self?.editVersion += 1
            self?.refresh()
        }
        shelf.start()
    }

    func enableShortcuts() {
        unavailableShortcuts = shortcuts.register()
    }

    var filteredFiles: [CaptureFile] {
        let words = SearchIndex.words(from: libraryQuery)
        guard !words.isEmpty else { return files }
        return files.filter { shelf.store.searchIndex.matches($0.url, words: words) }
    }

    func chooseCaptureFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Capture Folder"
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = captureFolder
        if panel.runModal() == .OK { captureFolder = panel.url }
    }

    func addWatchedFolder() {
        guard watchedFolders.count < FolderWatcher.maxWatchedFolders else { return }
        let panel = NSOpenPanel()
        panel.title = "Watch Folder on Shelf"
        panel.prompt = "Watch"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            let std = url.standardizedFileURL
            if !watchedFolders.contains(where: { $0.standardizedFileURL == std }) {
                watchedFolders.append(std)
            }
        }
    }

    func removeWatchedFolder(_ folder: URL) {
        watchedFolders.removeAll { $0.standardizedFileURL == folder.standardizedFileURL }
    }

    func refresh() {
        do {
            var combined = try library.contents()
            let inboxLibrary = CaptureLibrary(directory: ScreenshotInbox.folder)
            if let inboxFiles = try? inboxLibrary.contents(), !inboxFiles.isEmpty {
                let seen = Set(combined.map(\.id))
                combined.append(contentsOf: inboxFiles.filter { !seen.contains($0.id) })
                combined.sort { a, b in
                    let da = (try? a.url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                    let db = (try? b.url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                    return da > db
                }
            }
            files = combined
        } catch { failure = error.localizedDescription }
    }

    func capture(_ mode: CaptureMode, revealSavedScreenshot: Bool = false) {
        guard activeMode == nil, !showingPermissionNotice else { return }
        textFeedback.dismiss()
        if shelf.store.revealed {
            shelf.hideShelf()
        }
        guard !mode.needsScreenRecordingAccess || CGPreflightScreenCaptureAccess() else {
            showScreenRecordingSetup()
            if mode == .text { textFeedback.show(.failed) }
            return
        }
        activeMode = mode
        status = ""
        let output = library.temporaryOutput(for: mode)
        let previousApp = NSWorkspace.shared.frontmostApplication
        let includesFrameCapture = mode.includesFrameCapture(
            whenFrontmost: previousApp?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        )
        Task {
            let windows = includesFrameCapture ? [] : NSApp.windows.filter { $0.isVisible && $0.canBecomeKey }
            windows.forEach { $0.orderOut(nil) }
            var textResult: TextCaptureResult?
            var didSaveScreenshot = false
            defer {
                try? FileManager.default.removeItem(at: output)
                windows.forEach { $0.orderFront(nil) }
                activeMode = nil
                if didSaveScreenshot && revealSavedScreenshot && openLibraryAfterScreenshot {
                    openLibrary?()
                    NSApp.activate()
                } else if mode.usesRegion, NSApp.isActive,
                          previousApp?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                    previousApp?.activate()
                }
                if let textResult { textFeedback.show(textResult) }
            }
            do {
                if mode == .text {
                    try await Task.sleep(for: .milliseconds(250))
                    guard let image = try await StillCapture.capture(.text, cursor: false) else {
                        status = "Capture canceled"
                        textResult = .canceled
                        return
                    }
                    if NSApp.isActive, previousApp?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                        previousApp?.activate()
                    }
                    textResult = try await deliverRecognizedText(
                        ScreenCapture.recognizeText(in: image), to: textDestination
                    )
                    return
                }
                try FileManager.default.createDirectory(at: library.directory, withIntermediateDirectories: true)
                try await Task.sleep(for: .milliseconds(250))
                let completed: Bool
                if mode == .recording {
                    completed = try await ScreenCapture.run(
                        mode, cursor: cursor, microphone: microphone, systemAudio: systemAudio, output: output
                    )
                } else if let image = try await StillCapture.capture(
                    mode, cursor: cursor, includesFrameCapture: includesFrameCapture
                ) {
                    try CaptureLibrary.writePNG(image, to: output)
                    completed = true
                } else {
                    completed = false
                }
                if completed {
                    let file = try library.save(output)
                    refresh()
                    selection = file.url
                    didSaveScreenshot = !file.isVideo
                    status = "Capture saved"
                    shelf.handleIncomingItem(url: file.url, captureRect: StillCapture.lastCapturedScreenRect)
                    if !file.isVideo {
                        if autoCopyScreenshots { copyImage(file, savedStatus: "Capture saved and copied") }
                        saveScreenshotCopy(file)
                    }
                } else {
                    status = "Capture canceled"
                }
            } catch {
                if mode == .text {
                    textResult = .failed
                    status = "Text capture failed"
                } else {
                    failure = error.localizedDescription
                }
            }
        }
    }

    func openMarkupStudio(for url: URL) {
        MarkupStudioController.shared.open(
            url: url,
            onSaveInPlace: { [weak self] targetURL, rendered in
                try CaptureLibrary.writePNG(rendered, to: targetURL)
                self?.editVersion += 1
                self?.refresh()
                self?.shelf.store.reloadThumbnail(at: targetURL)
                self?.status = "Markup saved"
                if self?.autoCopyScreenshots == true {
                    self?.copyImage(CaptureFile(url: targetURL), savedStatus: "Markup saved and copied")
                }
            },
            onSaveCopy: { [weak self] rendered in
                try self?.saveMarkup(rendered)
            },
            onSystemMarkupSaved: { [weak self] savedURL in
                self?.editVersion += 1
                self?.refresh()
                self?.shelf.store.reloadThumbnail(at: savedURL)
                self?.status = "System Markup saved"
            }
        )
    }

    private func showScreenRecordingSetup() {
        showingPermissionNotice = true
        defer { showingPermissionNotice = false }
        status = "Screen recording permission required"
        let alert = NSAlert()
        alert.messageText = "Allow rCapture to capture your screen"
        alert.informativeText = "In Screen & System Audio Recording, enable rCapture. If it isn’t listed, click + and select rCapture from Applications. Quit and reopen rCapture after granting access."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func saveMarkup(_ image: CGImage) throws {
        let output = library.temporaryOutput(for: .area)
        defer { try? FileManager.default.removeItem(at: output) }
        try CaptureLibrary.writePNG(image, to: output)
        let saved = try library.save(output)
        refresh()
        selection = saved.id
        status = "Markup saved as a new capture"
        shelf.handleIncomingItem(url: saved.url)
        if autoCopyScreenshots {
            copyImage(saved, savedStatus: "Markup saved and copied")
        }
        saveScreenshotCopy(saved)
    }

    private func saveScreenshotCopy(_ file: CaptureFile) {
        guard let captureFolder else { return }
        do {
            try library.copyScreenshot(file, to: captureFolder)
        } catch {
            failure = "The screenshot is in your library. Its copy couldn’t be saved to \(captureFolder.lastPathComponent)."
        }
    }

    func togglePin(_ file: CaptureFile) {
        if let existing = shelf.store.items.first(where: { $0.url.standardizedFileURL == file.url.standardizedFileURL }) {
            if existing.held {
                HeldWindowController.hangBack(existing.id)
            } else {
                shelf.store.hold(existing.id)
            }
            return
        }
        if let item = shelf.store.ingest(url: file.url, playSound: false) {
            shelf.store.hold(item.id)
        }
    }

    func copy(_ file: CaptureFile) {
        if file.isVideo {
            do {
                try CaptureClipboard.copyFiles([file.url])
                status = "Copied to clipboard"
            } catch {
                status = "Could not copy the recording"
            }
        } else {
            copyImage(file, savedStatus: "Copied to clipboard")
        }
    }

    func copyPath(_ file: CaptureFile) {
        if (try? CaptureClipboard.copyTerminalPaths([file.url])) != nil {
            status = "Path copied"
        }
    }

    private func copyImage(_ file: CaptureFile, savedStatus: String) {
        do {
            try CaptureClipboard.copyImage(at: file.url)
            status = savedStatus
        } catch {
            failure = "Could not copy the image. The file is still in the library."
        }
    }

    @discardableResult
    private func deliverRecognizedText(_ text: String, to destination: TextCaptureDestination) throws -> TextCaptureResult {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = "No text found"
            return .failed
        }
        switch destination {
        case .clipboard:
            try CaptureClipboard.copyText(text)
            status = "Text copied"
            return .copied
        case .file:
            try library.saveText(text, to: captureFolder ?? library.directory)
            status = "Text file saved"
            return .saved
        }
    }

    func extractText(_ file: CaptureFile) {
        Task {
            do {
                let result = try await deliverRecognizedText(ScreenCapture.recognizeText(in: file.url), to: .clipboard)
                textFeedback.show(result)
            } catch { failure = error.localizedDescription }
        }
    }

    func trash(_ file: CaptureFile) {
        do {
            try FileManager.default.trashItem(at: file.url, resultingItemURL: nil)
            selection = nil
            refresh()
            shelf.store.pruneMissingFiles()
        } catch { failure = error.localizedDescription }
    }
}

// MARK: - Menu Bar

private struct CaptureMenu: View {
    @Environment(\.openWindow) private var openWindow
    @Bindable var model: CaptureModel

    var body: some View {
        let toggleHint = model.toggleShelfShortcut.map { " (\($0.label))" } ?? ""
        let searchHint = model.searchShelfShortcut.map { " (\($0.label))" } ?? ""
        Button((model.shelf.store.revealed ? "Hide Top Shelf" : "Show Top Shelf") + toggleHint) {
            model.shelf.toggleShelf()
        }
        Button("Search Shelf…" + searchHint) {
            model.shelf.openSearch()
        }
        if model.shelf.store.canUndo {
            Button("Undo Shelf Action") {
                model.shelf.store.undo()
            }
        }
        if !model.shelf.store.looseItems.isEmpty {
            Button("Clear Loose Items") {
                model.shelf.store.takeDownAll()
            }
        }

        Divider()

        ForEach(CaptureMode.allCases) { mode in
            Button(mode.rawValue, systemImage: mode.icon) { model.capture(mode) }
                .disabled(model.activeMode != nil)
        }

        Divider()

        Menu("Hang What You Copy") {
            Toggle("Images", isOn: $model.watchClipboardImages)
            Toggle("Text Notes", isOn: $model.watchClipboardText)
            Toggle("Web Links", isOn: $model.watchClipboardLinks)
        }

        Menu("Top Shelf") {
            Menu("Card Size") {
                ForEach(ShelfCardSize.allCases) { size in
                    Toggle(size.rawValue, isOn: Binding(
                        get: { model.shelf.store.cardSize == size },
                        set: { if $0 { model.shelf.store.cardSize = size } }
                    ))
                }
            }
            Menu("Keep on Shelf") {
                ForEach(ShelfCapacity.allCases) { cap in
                    Toggle(cap.label, isOn: Binding(
                        get: { model.shelf.store.capacity == cap },
                        set: { if $0 { model.shelf.store.capacity = cap } }
                    ))
                }
            }
            Divider()
            Toggle("Reveal on Menu Bar Hover", isOn: Binding(
                get: { model.shelf.store.revealOnMenuBarHover },
                set: { model.shelf.store.revealOnMenuBarHover = $0 }
            ))
            Toggle("Drop on New Capture", isOn: Binding(
                get: { model.shelf.store.revealOnNewCapture },
                set: { model.shelf.store.revealOnNewCapture = $0 }
            ))
            Toggle("Zoom on Hover", isOn: Binding(
                get: { model.shelf.store.zoomOnHover },
                set: { model.shelf.store.zoomOnHover = $0 }
            ))
            Toggle("Show Over Full Screen Apps", isOn: $model.showOverFullScreen)
            Toggle("Sounds", isOn: Binding(
                get: { model.shelf.store.soundsEnabled },
                set: { model.shelf.store.soundsEnabled = $0 }
            ))
            Divider()
            Toggle("Handle macOS Screenshots (Inbox)", isOn: $model.handleMacOSScreenshots)
        }

        Divider()

        Button("Open Library") {
            openWindow(id: "library")
            NSApp.activate()
        }
        SettingsLink { Text("Settings…") }
        Toggle("Open at Login", isOn: Binding(
            get: { model.shelf.launchAtLogin },
            set: { model.shelf.launchAtLogin = $0 }
        ))
        Button("Quit rCapture") { NSApp.terminate(nil) }
    }
}

// MARK: - Settings

private struct SettingsWindowView: View {
    @Bindable var model: CaptureModel
    let updaterController: SPUStandardUpdaterController

    var body: some View {
        TabView {
            shelfTab
                .tabItem { Label("Shelf", systemImage: "rectangle.topthird.inset.filled") }
            captureTab
                .tabItem { Label("Capture", systemImage: "viewfinder") }
            clipboardTab
                .tabItem { Label("Clipboard", systemImage: "doc.on.clipboard") }
            shortcutsTab
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }
            UpdatesSettings(controller: updaterController)
                .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
            SharingSettings(model: model)
                .tabItem { Label("Sharing", systemImage: "link") }
        }
        .padding(12)
        .frame(minWidth: 540, minHeight: 460)
    }

    private var shelfTab: some View {
        Form {
            Section("Apple-Glass Top Shelf") {
                Picker("Card size", selection: Binding(
                    get: { model.shelf.store.cardSize },
                    set: { model.shelf.store.cardSize = $0 }
                )) {
                    ForEach(ShelfCardSize.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                Picker("Keep on shelf", selection: Binding(
                    get: { model.shelf.store.capacity },
                    set: { model.shelf.store.capacity = $0 }
                )) {
                    ForEach(ShelfCapacity.allCases) { Text($0.label).tag($0) }
                }

                Toggle("Reveal when resting pointer in middle of menu bar", isOn: Binding(
                    get: { model.shelf.store.revealOnMenuBarHover },
                    set: { model.shelf.store.revealOnMenuBarHover = $0 }
                ))
                Toggle("Drop shelf briefly when a new capture lands", isOn: Binding(
                    get: { model.shelf.store.revealOnNewCapture },
                    set: { model.shelf.store.revealOnNewCapture = $0 }
                ))
                Toggle("Zoom card preview on hover", isOn: Binding(
                    get: { model.shelf.store.zoomOnHover },
                    set: { model.shelf.store.zoomOnHover = $0 }
                ))
                Toggle("Allow shelf over full-screen apps", isOn: $model.showOverFullScreen)
                Toggle("Play subtle sound on arrival", isOn: Binding(
                    get: { model.shelf.store.soundsEnabled },
                    set: { model.shelf.store.soundsEnabled = $0 }
                ))
                Toggle("Open at login", isOn: Binding(
                    get: { model.shelf.launchAtLogin },
                    set: { model.shelf.launchAtLogin = $0 }
                ))
            }

            Section("macOS Screenshots & Watched Folders") {
                Toggle("Handle macOS screenshots (skip Desktop & 5s thumbnail)", isOn: $model.handleMacOSScreenshots)
                Text("Redirects Cmd-Shift-3/4/5 to rCapture’s inbox and restores your macOS settings cleanly when turned off or when rCapture quits.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                ForEach(model.watchedFolders, id: \.path) { folder in
                    HStack {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(folder.lastPathComponent)
                            .help(folder.path)
                        Spacer()
                        Button("Remove") { model.removeWatchedFolder(folder) }
                            .buttonStyle(.borderless)
                    }
                }
                if model.watchedFolders.count < FolderWatcher.maxWatchedFolders {
                    Button("Add Watched Folder…") { model.addWatchedFolder() }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var captureTab: some View {
        Form {
            Section("Screenshots") {
                LabeledContent("Save copies to") {
                    HStack {
                        if let folder = model.captureFolder {
                            Text(folder.lastPathComponent)
                                .lineLimit(1)
                                .help(folder.path)
                        } else {
                            Text("rCapture Library")
                                .foregroundStyle(.secondary)
                        }
                        Button("Choose Folder…") { model.chooseCaptureFolder() }
                    }
                }
                if model.captureFolder != nil {
                    Button("Use rCapture Library Only") { model.captureFolder = nil }
                }
                Toggle("Copy screenshots and saved edits automatically", isOn: $model.autoCopyScreenshots)
                Toggle("Open Library window after shortcut screenshot", isOn: $model.openLibraryAfterScreenshot)
                Toggle("Include cursor in display captures", isOn: $model.cursor)
            }
            Section("Text Capture") {
                Picker("When text is captured", selection: $model.textDestination) {
                    Text("Copy to Clipboard").tag(TextCaptureDestination.clipboard)
                    Text("Save as Text File").tag(TextCaptureDestination.file)
                }
                if model.textDestination == .file {
                    Text("Text files go to the selected folder or the rCapture Library folder.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Recording") {
                Toggle("Record microphone", isOn: $model.microphone)
                Toggle("Record system audio", isOn: $model.systemAudio)
            }
        }
        .formStyle(.grouped)
    }

    private var clipboardTab: some View {
        Form {
            Section("Hang What You Copy on the Top Shelf") {
                Toggle("Copied Images", isOn: $model.watchClipboardImages)
                Toggle("Copied Text (as Apple Notes–style cards)", isOn: $model.watchClipboardText)
                Toggle("Copied Web Links", isOn: $model.watchClipboardLinks)
            }
            Section("Privacy") {
                Text("Everything stays local on your Mac with 0600 file permissions. rCapture automatically ignores password fields, items marked concealed/transient by password managers, and Universal Clipboard items from other Apple devices.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var shortcutsTab: some View {
        Form {
            Section("Top Shelf & Search") {
                LabeledContent("Show / Hide Top Shelf") {
                    ShortcutRecorderButton(shortcut: $model.toggleShelfShortcut) {}
                }
                LabeledContent("Search Shelf (OCR + Notes + Links)") {
                    ShortcutRecorderButton(shortcut: $model.searchShelfShortcut) {}
                }
                if model.shelf.toggleShortcutUnavailable || model.shelf.searchShortcutUnavailable {
                    Text("A shelf shortcut is in use by another app. Record a different key combination or click Retry.")
                        .foregroundStyle(.secondary)
                    Button("Retry Shelf Shortcuts") { model.shelf.refreshHotKeys() }
                }
            }
            Section("Capture Shortcuts") {
                ForEach(CaptureShortcut.allCases) { shortcut in
                    LabeledContent(shortcut.title, value: shortcut.label)
                }
                if !model.unavailableShortcuts.isEmpty {
                    Text("Unavailable: " + model.unavailableShortcuts.map(\.label).joined(separator: ", "))
                    Text("Turn off the matching system shortcuts under Keyboard → Keyboard Shortcuts → Screenshots, or enable Inbox mode in the Shelf tab to use native macOS shortcuts directly.")
                        .foregroundStyle(.secondary)
                    Button("Open Keyboard Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Button("Retry Shortcuts") { model.enableShortcuts() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Refreshed Apple-Native Library Window

private struct LibraryView: View {
    @Environment(\.openWindow) private var openWindow
    @FocusState private var libraryDetailFocused: Bool
    @Bindable var model: CaptureModel

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Capture")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .padding(.horizontal, 6)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(CaptureMode.allCases) { mode in
                        Button {
                            model.capture(mode)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: mode.icon)
                                    .foregroundStyle(CaptureTheme.accentText)
                                    .frame(width: 16)
                                    .accessibilityHidden(true)
                                Text(mode.rawValue)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                if let shortcut = CaptureShortcut.forMode(mode) {
                                    Text(shortcut.label)
                                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                        .fixedSize()
                                        .accessibilityLabel(shortcut.spokenLabel)
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(CaptureSidebarButtonStyle())
                        .disabled(model.activeMode != nil)
                    }
                }
                .padding(10)

                Divider()

                // Search captures by OCR text or filename right in Library
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    TextField("Search captures (OCR)…", text: $model.libraryQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !model.libraryQuery.isEmpty {
                        Button { model.libraryQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)

                List(selection: $model.selection) {
                    Section("Library (\(model.filteredFiles.count))") {
                        ForEach(model.filteredFiles) { file in
                            LibraryThumbnailRow(file: file, reloadVersion: model.editVersion)
                                .tag(file.id)
                        }
                    }
                }
                .listStyle(.sidebar)
            }
            .navigationSplitViewColumnWidth(min: 230, ideal: 268)
        } detail: {
            Group {
                if let file = model.files.first(where: { $0.id == model.selection }) {
                    CaptureDetail(file: file, model: model)
                        .id(file.id)
                } else {
                    CaptureEmptyState(model: model)
                }
            }
            .focusable()
            .focusEffectDisabled()
            .focused($libraryDetailFocused)
            .defaultFocus($libraryDetailFocused, true)
        }
        .navigationTitle("rCapture")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                if let mode = model.activeMode {
                    ProgressView().controlSize(.small).accessibilityLabel("Capturing \(mode.rawValue)")
                } else if !model.status.isEmpty {
                    Text(model.status)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    model.shelf.toggleShelf()
                } label: {
                    Label("Top Shelf", systemImage: "rectangle.topthird.inset.filled")
                }
                .help("Show or hide the floating Apple-glass top shelf" + (model.toggleShelfShortcut.map { " (\($0.label))" } ?? ""))
            }
        }
        .onAppear {
            let action = openWindow
            model.openLibrary = { action(id: "library") }
        }
        .task { model.refresh() }
        .alert("rCapture", isPresented: Binding(
            get: { model.failure != nil },
            set: { if !$0 { model.failure = nil } }
        )) {
            Button("OK", role: .cancel) { model.failure = nil }
        } message: {
            Text(model.failure ?? "")
        }
    }
}

private struct LibraryThumbnailRow: View {
    let file: CaptureFile
    let reloadVersion: Int
    @State private var thumb: NSImage?

    private var loadKey: String { "\(file.url.path)#\(reloadVersion)" }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                if let thumb {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: file.isVideo ? "film" : "photo")
                        .foregroundStyle(.secondary)
                }
                if file.isVideo {
                    Image(systemName: "play.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(.black.opacity(0.55), in: Circle())
                }
            }
            .frame(width: 44, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(friendlyDateTitle(for: file.url))
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Text(file.isVideo ? "Screen Recording" : "Screenshot")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .task(id: loadKey) {
            let url = file.url
            thumb = await Task.detached(priority: .utility) {
                ShelfThumbnails.makeThumbnail(for: url, maxPixels: 140)
            }.value
        }
    }

    private func friendlyDateTitle(for url: URL) -> String {
        if let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) {
            return created.formatted(date: .abbreviated, time: .shortened)
        }
        return file.title
    }
}

private struct CaptureEmptyState: View {
    let model: CaptureModel

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "viewfinder")
                .font(.system(size: 44, weight: .ultraLight))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Capture your screen")
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            Text("Choose an area, window, or display — or hover the middle of your menu bar to reveal the glass shelf.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            HStack(spacing: 10) {
                Button("Area Capture", systemImage: "viewfinder") { model.capture(.area) }
                    .buttonStyle(.borderedProminent)
                Button("Show Top Shelf", systemImage: "rectangle.topthird.inset.filled") { model.shelf.toggleShelf() }
                    .buttonStyle(.bordered)
            }
            .padding(.top, 4)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct CaptureDetail: View {
    let file: CaptureFile
    let model: CaptureModel
    @State private var markup: MarkupSession?

    var body: some View {
        VStack(spacing: 10) {
            if let markup {
                InlineMarkupBar(session: markup, cancel: { self.markup = nil }, save: saveMarkup)
                if let error = markup.failure {
                    Text(error).foregroundStyle(.red)
                }
            }
            if file.isVideo {
                RecordingPreview(url: file.url, reloadVersion: model.editVersion)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                OriginalImageViewer(url: file.url, markup: markup, reloadVersion: model.editVersion)
            }
        }
        .padding(18)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Copy", systemImage: "doc.on.doc") { model.copy(file) }
                    .help("Copy to clipboard")

                if !file.isVideo {
                    Button("Markup", systemImage: "pencil.tip") {
                        model.openMarkupStudio(for: file.url)
                    }
                    .help("Open Apple-style rCapture Markup Studio")
                    Button("Copy Text", systemImage: "text.viewfinder") { model.extractText(file) }
                        .help("Extract text on-device (OCR)")
                    Button("Hold", systemImage: "macwindow.on.rectangle") { model.togglePin(file) }
                        .help("Float glass window on screen")
                } else {
                    Button("Trim", systemImage: "scissors") {
                        VideoTrimmer.shared.edit(file.url)
                    }
                    .help("Trim recording in place")
                }

                ShareLink(item: file.url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .help("Share via AirDrop, Messages, Mail, and more")

                CloudActions(file: file, model: model)

                Menu {
                    Button("Copy Path", systemImage: "terminal") { model.copyPath(file) }
                    if !file.isVideo {
                        Button("System Markup…", systemImage: "scribble.variable") {
                            SystemMarkupBridge.shared.edit(file.url)
                        }
                        Button("Inline Markup", systemImage: "pencil.and.outline") {
                            markup = MarkupSession()
                        }
                        .disabled(markup != nil)
                    }
                    Button("Quick Look", systemImage: "eye") {
                        QuickLookController.shared.show([file.url], at: 0)
                    }
                    Button("Show in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([file.url])
                    }
                    Divider()
                    Button("Move to Trash", systemImage: "trash", role: .destructive) { model.trash(file) }
                        .disabled(model.cloud.link(for: file) != nil || model.cloud.busy)
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .help("More actions")
            }
        }
    }

    private func saveMarkup() {
        guard let markup else { return }
        do {
            guard let original = OriginalImageViewer.loadOriginal(at: file.url) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try model.saveMarkup(MarkupRenderer.render(original, marks: markup.finishedMarks))
            self.markup = nil
        } catch {
            markup.failure = error.localizedDescription
        }
    }
}

private struct RecordingPreview: View {
    let url: URL
    var reloadVersion: Int = 0
    @State private var player: AVPlayer?

    private var loadKey: String { "\(url.path)#\(reloadVersion)" }

    var body: some View {
        VideoPlayer(player: player)
            .task(id: loadKey) { player = AVPlayer(url: url) }
            .onDisappear { player?.pause() }
    }
}

@MainActor
private func verifyLocalWorkflow(at root: URL) throws {
    let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let library = CaptureLibrary(directory: directory)
    _ = try library.contents()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = library.temporaryOutput(for: .area)
    let pixel = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8,
        samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )
    guard let pixel else { throw CocoaError(.fileWriteUnknown) }
    pixel.setColor(.red, atX: 0, y: 0)
    guard let png = pixel.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try png.write(to: file)
    let saved = try library.save(file)
    let reopened = try library.contents()
    guard reopened == [saved], !saved.isVideo, NSImage(contentsOf: saved.url)?.isValid == true else {
        throw CocoaError(.fileReadCorruptFile)
    }
}
