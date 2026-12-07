import AppKit
import Vision

/// On-device Vision OCR & full-text index for every screenshot, recording thumbnail, note,
/// and link on the shelf. Runs silently on a utility queue and caches results with 0600 permissions.
@MainActor
final class SearchIndex {
    private struct Entry: Codable {
        var modified: Double
        var text: String
    }

    private var entries: [String: Entry] = [:]
    private var inFlight: Set<String> = []
    private var saveWork: DispatchWorkItem?
    private let queue = DispatchQueue(label: "com.framecapture.desktop.ocr-index", qos: .utility)
    private let storageFile: URL

    var onChange: () -> Void = {}

    static let defaultStorageFile: URL = {
        URL.applicationSupportDirectory
            .appendingPathComponent("FrameCapture/SearchIndex.json")
    }()

    init(storageFile: URL = SearchIndex.defaultStorageFile) {
        self.storageFile = storageFile
        if let data = try? Data(contentsOf: storageFile),
           let saved = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = saved
        }
    }

    /// Synchronizes indexed entries with the live set of URLs on the shelf.
    func update(_ urls: [URL]) {
        let livePaths = Set(urls.map { $0.standardizedFileURL.path })
        let before = entries.count
        entries = entries.filter { livePaths.contains($0.key) }
        if entries.count != before { scheduleSave() }

        for url in urls where !ShelfThumbnails.isNote(url) {
            indexIfNeeded(url)
        }
    }

    /// Directly seeds a folded text entry (useful for tests or immediate OCR results).
    func setIndexedText(_ text: String, for url: URL, modified: Double? = nil) {
        let std = url.standardizedFileURL
        let mtime = modified ?? ShelfNote.modificationDate(std)?.timeIntervalSince1970 ?? 0
        entries[std.path] = Entry(modified: mtime, text: Self.fold(text))
        scheduleSave()
        onChange()
    }

    func indexedText(for url: URL) -> String {
        entries[url.standardizedFileURL.path]?.text ?? ""
    }

    /// Returns true if all query words appear in the item's OCR text, note contents, link, or filename.
    func matches(_ url: URL, words: [String]) -> Bool {
        guard !words.isEmpty else { return true }
        let std = url.standardizedFileURL
        let corpus: String
        if ShelfThumbnails.isNote(std) {
            guard let note = ShelfNote.cached(std) else { return false }
            var parts = [note.title, note.body, note.rawText, std.deletingPathExtension().lastPathComponent]
            if let link = note.link {
                parts.append(link.absoluteString)
            }
            corpus = Self.fold(parts.joined(separator: "\n"))
        } else {
            let ocr = entries[std.path]?.text ?? ""
            let name = Self.fold(std.deletingPathExtension().lastPathComponent)
            corpus = ocr.isEmpty ? name : ocr + "\n" + name
        }
        return words.allSatisfy { corpus.contains($0) }
    }

    nonisolated static func words(from query: String) -> [String] {
        fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    nonisolated static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private func indexIfNeeded(_ url: URL) {
        let std = url.standardizedFileURL
        let path = std.path
        guard !inFlight.contains(path),
              let modified = ShelfNote.modificationDate(std)?.timeIntervalSince1970 else { return }
        if entries[path]?.modified == modified { return }

        inFlight.insert(path)
        queue.async { [weak self] in
            let text = Self.recognizeText(at: std) ?? ""
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.inFlight.remove(path)
                    self.entries[path] = Entry(modified: modified, text: Self.fold(text))
                    self.scheduleSave()
                    self.onChange()
                }
            }
        }
    }

    nonisolated private static func recognizeText(at url: URL) -> String? {
        guard let image = ShelfThumbnails.makeThumbnail(for: url, maxPixels: 2400)?
            .cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            return nil
        }
        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let file = storageFile
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let data = try? JSONEncoder().encode(self.entries) else { return }
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }
}
