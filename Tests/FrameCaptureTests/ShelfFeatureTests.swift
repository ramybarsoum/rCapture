import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import FrameCapture

private func makeSyntheticPNG(at url: URL, width: Int = 32, height: Int = 20) throws {
    let context = try #require(CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(CGColor(red: 0.44, green: 0.44, blue: 1.0, alpha: 1.0))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    try CaptureLibrary.writePNG(image, to: url)
}

@MainActor
@Test func searchIndexFoldsUnicodeAndMatchesMultiWordQueries() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let storage = dir.appendingPathComponent("SearchIndex.json")
    let index = SearchIndex(storageFile: storage)
    let shot = dir.appendingPathComponent("shot.png")
    try makeSyntheticPNG(at: shot)

    index.setIndexedText("Menú de Configuración\nQuarterly Revenue 2026", for: shot)
    #expect(index.matches(shot, words: SearchIndex.words(from: "menu 2026")))
    #expect(index.matches(shot, words: SearchIndex.words(from: "configuracion revenue")))
    #expect(!index.matches(shot, words: SearchIndex.words(from: "menu nonexistent")))

    // Notes and links are searched directly from parsed content
    let noteURL = dir.appendingPathComponent("DesignNote.txt")
    try Data("Apple Glass Shelf\nConcentric squircles and specular borders".utf8).write(to: noteURL)
    #expect(index.matches(noteURL, words: SearchIndex.words(from: "glass squircles")))

    let linkURL = dir.appendingPathComponent("Reference.txt")
    try Data("https://developer.apple.com/design/human-interface-guidelines".utf8).write(to: linkURL)
    #expect(index.matches(linkURL, words: SearchIndex.words(from: "apple guidelines")))
}

@Test func clipboardPrivacyFiltersRejectSensitiveAndRemoteTypes() {
    let plain: Set<NSPasteboard.PasteboardType> = [.string]
    #expect(!ClipboardWatcher.shouldIgnoreText(types: plain, secureInput: false))
    #expect(ClipboardWatcher.shouldIgnoreText(types: plain, secureInput: true))

    #expect(ClipboardWatcher.shouldIgnoreText(
        types: [.string, .init("org.nspasteboard.ConcealedType")],
        secureInput: false
    ))
    #expect(ClipboardWatcher.shouldIgnoreText(
        types: [.string, .init("org.nspasteboard.TransientType")],
        secureInput: false
    ))
    #expect(ClipboardWatcher.shouldIgnoreText(
        types: [.string, .init("com.apple.is-remote-clipboard")],
        secureInput: false
    ))
    #expect(ClipboardWatcher.shouldIgnoreText(
        types: [.string, rCaptureSelfCopyType],
        secureInput: false
    ))

    #expect(!ClipboardWatcher.shouldIgnoreImage(types: [.png]))
    #expect(ClipboardWatcher.shouldIgnoreImage(types: [.png, .string]))
    #expect(ClipboardWatcher.shouldIgnoreImage(types: [.png, rCaptureSelfCopyType]))
}

@Test func shelfNoteClassifiesLinksCodeAndMarkdown() {
    #expect(ShelfNote.webAddress("https://tendedero.app/press/")?.host == "tendedero.app")
    #expect(ShelfNote.webAddress("not a url with spaces") == nil)
    #expect(ShelfNote.webAddress("ftp://example.com") == nil)

    #expect(ShelfNote.looksLikeCode("import SwiftUI\nstruct Card: View {\n    var body: some View {}\n}"))
    #expect(!ShelfNote.looksLikeCode("Remember to pick up groceries\nand call Alex at 5pm"))

    #expect(ShelfNote.looksLikeMarkdown("# Release Notes\n- Added Apple-glass top shelf\n- Added OCR search"))
}

@Test func terminalPathEscapingHandlesSpacesAndQuotes() {
    #expect(CaptureClipboard.shellEscape("/Users/ramy/capture.png") == "/Users/ramy/capture.png")
    #expect(CaptureClipboard.shellEscape("/Users/ramy/My Captures/shot 1.png") == "'/Users/ramy/My Captures/shot 1.png'")
    #expect(CaptureClipboard.shellEscape("/tmp/it's.png") == "'/tmp/it'\\''s.png'")
}

@MainActor
@Test func shelfStorePinningBulkActionsAndUndoRestoreItems() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let index = SearchIndex(storageFile: dir.appendingPathComponent("index.json"))
    let store = ShelfStore(capturesDirectory: dir, searchIndex: index)
    store.soundsEnabled = false

    let img1 = dir.appendingPathComponent("one.png")
    let img2 = dir.appendingPathComponent("two.png")
    let img3 = dir.appendingPathComponent("three.png")
    try makeSyntheticPNG(at: img1)
    try makeSyntheticPNG(at: img2)
    try makeSyntheticPNG(at: img3)

    let item1 = try #require(store.ingest(url: img1, playSound: false))
    let item2 = try #require(store.ingest(url: img2, playSound: false))
    let item3 = try #require(store.ingest(url: img3, playSound: false))
    #expect(store.items.count == 3)

    // Pin item3 -> moves to pinned section at index 0
    store.pin([item3.id])
    #expect(store.pinnedItems.map(\.id) == [item3.id])
    #expect(store.looseItems.map(\.id) == [item1.id, item2.id])

    // Undo unpins item3
    #expect(store.canUndo)
    store.undo()
    #expect(store.pinnedItems.isEmpty)

    // Re-pin item1, then take down everything to the right of item1
    store.pin([item1.id])
    store.takeDownSide(of: item1.id, toTheLeft: false)
    #expect(store.items.map(\.id) == [item1.id])

    // Undo restores the cleared loose items
    store.undo()
    #expect(store.items.count == 3)
}

@Test func glassLayoutPreservesConcentricGeometryAndAspectRatio() {
    #expect(GlassFrameMetrics.innerRadius == GlassFrameMetrics.radius - GlassFrameMetrics.inset)
    let small = ShelfLayout.photoSize(for: CGSize(width: 1920, height: 1080), cardSize: .small)
    let medium = ShelfLayout.photoSize(for: CGSize(width: 1920, height: 1080), cardSize: .medium)
    let large = ShelfLayout.photoSize(for: CGSize(width: 1920, height: 1080), cardSize: .large)
    #expect(small.width < medium.width && medium.width < large.width)
    #expect(abs((medium.width / medium.height) - (16.0 / 9.0)) < 0.08)
}
