import AppKit

@MainActor
enum CaptureClipboard {
    static func copyImage(at url: URL, to clipboard: NSPasteboard = .general) throws {
        let png = try Data(contentsOf: url)
        guard let image = NSImage(data: png), image.isValid else { throw CocoaError(.fileReadCorruptFile) }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff = image.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        item.setData(Data(), forType: rCaptureSelfCopyType)
        try write([item], to: clipboard)
    }

    static func copyText(_ text: String, rtf: Data? = nil, to clipboard: NSPasteboard = .general) throws {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if let rtf {
            item.setData(rtf, forType: .rtf)
        }
        item.setData(Data(), forType: rCaptureSelfCopyType)
        try write([item], to: clipboard)
    }

    static func copyFiles(_ urls: [URL], to clipboard: NSPasteboard = .general) throws {
        let items: [NSPasteboardItem] = urls.map { url in
            let item = NSPasteboardItem()
            item.setString(url.absoluteString, forType: .fileURL)
            item.setData(Data(), forType: rCaptureSelfCopyType)
            return item
        }
        try write(items, to: clipboard)
    }

    /// Shell-escaped path(s) ready to paste straight into a terminal.
    static func copyTerminalPaths(_ urls: [URL], to clipboard: NSPasteboard = .general) throws {
        let formatted = urls.map { shellEscape($0.path) }.joined(separator: " ")
        try copyText(formatted, to: clipboard)
    }

    nonisolated static func shellEscape(_ path: String) -> String {
        if path.range(of: #"[^A-Za-z0-9_./:-]"#, options: .regularExpression) == nil {
            return path
        }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func write(_ items: [NSPasteboardItem], to clipboard: NSPasteboard) throws {
        clipboard.clearContents()
        guard clipboard.writeObjects(items) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
