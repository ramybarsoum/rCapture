import AppKit
import Foundation

/// Watches a directory for new images (and optionally screen recordings) off the main thread
/// so TCC prompts never block app launch, and waits for file sizes to stabilize before emitting
/// newly downloaded files.
@MainActor
final class FolderWatcher {
    let folder: URL
    let acceptsRecordings: Bool
    let onlyTaggedScreenshots: Bool

    private var known: Set<String>?
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private var starting = false
    private var stopped = false
    private var unfinished: [URL: Int] = [:]
    private var firstSeen: [URL: Date] = [:]
    private var stabilityTimer: Timer?

    private let onNew: (URL) -> Void
    private let onChange: () -> Void
    private let launchDate = Date()

    static let desktopURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Desktop", isDirectory: true)

    private static let watchedKey = "shelfWatchedFolders"
    static let maxWatchedFolders = 3

    static var userWatchedFolders: [URL] {
        get {
            let paths = UserDefaults.standard.stringArray(forKey: watchedKey) ?? []
            return paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
        }
        set {
            let unique = Array(NSOrderedSet(array: newValue.map { $0.standardizedFileURL.path }).array as? [String] ?? [])
            UserDefaults.standard.set(Array(unique.prefix(maxWatchedFolders)), forKey: watchedKey)
        }
    }

    init(folder: URL,
         anyImage: Bool = true,
         acceptsRecordings: Bool = false,
         onNew: @escaping (URL) -> Void,
         onChange: @escaping () -> Void) {
        self.folder = folder.standardizedFileURL
        self.acceptsRecordings = acceptsRecordings
        self.onlyTaggedScreenshots = !anyImage && self.folder.path == Self.desktopURL.standardizedFileURL.path
        self.onNew = onNew
        self.onChange = onChange
    }

    func start() {
        stopped = false
        guard source == nil, !starting else { return }
        starting = true
        let path = folder.path
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            let fd = open(path, O_EVTONLY)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.attachDescriptor(fd)
                }
            }
        }
    }

    func stop() {
        stopped = true
        pending?.cancel()
        pending = nil
        stabilityTimer?.invalidate()
        stabilityTimer = nil
        source?.cancel()
        source = nil
        unfinished.removeAll()
        firstSeen.removeAll()
    }

    private func attachDescriptor(_ fd: Int32) {
        starting = false
        guard !stopped, fd >= 0 else {
            if fd >= 0 { close(fd) }
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: .main
        )
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleScan() }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
        scan(initial: true)
    }

    private func scheduleScan() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.scan(initial: false) }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func scan(initial: Bool) {
        guard !stopped else { return }
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .creationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let matching = entries.filter { url in
            let ext = url.pathExtension.lowercased()
            let validType = ShelfThumbnails.imageExtensions.contains(ext)
                || (acceptsRecordings && ShelfThumbnails.videoExtensions.contains(ext))
            guard validType else { return false }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return false }
            if onlyTaggedScreenshots {
                return Self.isMacOSScreenshot(url)
            }
            return true
        }

        let names = Set(matching.map(\.lastPathComponent))
        if initial || known == nil {
            known = names
            // Pick up anything created right around app launch while consent was pending.
            for url in matching {
                let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                if created >= launchDate {
                    enqueueForStability(url)
                }
            }
            return
        }

        let previous = known ?? []
        let added = matching.filter { !previous.contains($0.lastPathComponent) }
        let removed = !previous.subtracting(names).isEmpty
        known = names

        for url in added {
            enqueueForStability(url)
        }
        if removed {
            onChange()
        }
    }

    private func enqueueForStability(_ url: URL) {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > 0 && Self.isReadableMedia(url) {
            onNew(url)
            return
        }
        unfinished[url] = size
        firstSeen[url] = firstSeen[url] ?? Date()
        startStabilityTimerIfNeeded()
    }

    private func startStabilityTimerIfNeeded() {
        guard stabilityTimer == nil else { return }
        let timer = Timer(timeInterval: 0.45, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkUnfinished() }
        }
        RunLoop.main.add(timer, forMode: .common)
        stabilityTimer = timer
    }

    private func checkUnfinished() {
        let now = Date()
        var ready: [URL] = []
        var dropped: [URL] = []

        for (url, lastSize) in unfinished {
            guard FileManager.default.fileExists(atPath: url.path) else {
                dropped.append(url)
                continue
            }
            if let seen = firstSeen[url], now.timeIntervalSince(seen) > 600 {
                dropped.append(url)
                continue
            }
            let currentSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            if currentSize > 0 && currentSize == lastSize && Self.isReadableMedia(url) {
                ready.append(url)
            } else {
                unfinished[url] = currentSize
            }
        }

        for url in dropped {
            unfinished.removeValue(forKey: url)
            firstSeen.removeValue(forKey: url)
        }
        for url in ready {
            unfinished.removeValue(forKey: url)
            firstSeen.removeValue(forKey: url)
            onNew(url)
        }
        if unfinished.isEmpty {
            stabilityTimer?.invalidate()
            stabilityTimer = nil
        }
    }

    nonisolated private static func isReadableMedia(_ url: URL) -> Bool {
        if ShelfThumbnails.isVideo(url) {
            return ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 1024
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetCount(source) > 0
    }

    nonisolated private static func isMacOSScreenshot(_ url: URL) -> Bool {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return getxattr(path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0
        }
    }
}
