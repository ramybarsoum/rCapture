import AppKit
import CoreImage
import CoreMedia
@preconcurrency import ScreenCaptureKit

@MainActor
enum StillCapture {
    static var lastCapturedScreenRect: CGRect?

    static func capture(
        _ mode: CaptureMode, cursor: Bool, includesFrameCapture: Bool = false
    ) async throws -> CGImage? {
        lastCapturedScreenRect = nil
        if mode == .window {
            return try await captureWindow()
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else {
            throw CaptureFailure.noDisplay
        }

        if mode == .timed {
            try await Task.sleep(for: .seconds(5))
        }
        let excluded = includesFrameCapture ? [] : content.applications.filter {
            $0.processID == ProcessInfo.processInfo.processIdentifier
        }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        let snapshot = try await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: configuration(for: filter, cursor: cursor)
        )
        guard mode.usesRegion else {
            lastCapturedScreenRect = screen.frame
            return snapshot
        }
        guard let region = await RegionSelector.select(on: screen, snapshot: snapshot) else { return nil }
        guard let image = crop(snapshot, to: region, displaySize: screen.frame.size) else {
            throw CaptureFailure.noFrame
        }
        lastCapturedScreenRect = CGRect(
            x: screen.frame.minX + region.minX,
            y: screen.frame.maxY - region.maxY,
            width: region.width,
            height: region.height
        )
        return image
    }

    nonisolated static func crop(_ image: CGImage, to region: CGRect, displaySize: CGSize) -> CGImage? {
        guard displaySize.width > 0, displaySize.height > 0 else { return nil }
        let pixels = region.applying(CGAffineTransform(
            scaleX: CGFloat(image.width) / displaySize.width,
            y: CGFloat(image.height) / displaySize.height
        ))
        return image.cropping(to: pixels)
    }

    private static func configuration(for filter: SCContentFilter, cursor: Bool) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        let dimensions = pixelSize(for: filter.contentRect.size, scale: CGFloat(filter.pointPixelScale))
        configuration.width = Int(dimensions.width)
        configuration.height = Int(dimensions.height)
        configuration.showsCursor = cursor
        configuration.captureResolution = .best
        return configuration
    }

    nonisolated static func pixelSize(for size: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    private static func captureWindow() async throws -> CGImage? {
        let selection = CaptureSourcePicker()
        defer { SCContentSharingPicker.shared.isActive = false }
        guard let filter = try await selection.chooseWindow() else { return nil }
        return try await capturePickerFrame(
            filter: filter, configuration: configuration(for: filter, cursor: false)
        )
    }

    private static func capturePickerFrame(
        filter: SCContentFilter, configuration: SCStreamConfiguration
    ) async throws -> CGImage {
        let receiver = FirstCaptureFrame()
        let stream = SCStream(filter: filter, configuration: configuration, delegate: receiver)
        try stream.addStreamOutput(receiver, type: .screen, sampleHandlerQueue: receiver.queue)
        try await stream.startCapture()

        receiver.queue.asyncAfter(deadline: .now() + .seconds(5)) {
            receiver.finish(throwing: CaptureFailure.noFrame)
        }
        do {
            let frame = try await receiver.value()
            try await stream.stopCapture()
            return frame
        } catch {
            try? await stream.stopCapture()
            throw error
        }
    }
}

final class FirstCaptureFrame: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "com.framecapture.first-frame")
    private let context = CIContext()
    private let frames = AsyncThrowingStream<CGImage, Error>.makeStream(bufferingPolicy: .bufferingOldest(1))

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid,
              let metadata = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                  as? [[SCStreamFrameInfo: Any]],
              let status = metadata.first?[.status] as? Int,
              SCFrameStatus(rawValue: status) == .complete,
              let pixelBuffer = buffer.imageBuffer else { return }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        if let frame = context.createCGImage(image, from: image.extent) {
            accept(frame)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        finish(throwing: error)
    }

    func accept(_ image: CGImage) {
        frames.continuation.yield(image)
        frames.continuation.finish()
    }

    func finish(throwing error: any Error) {
        frames.continuation.finish(throwing: error)
    }

    func value() async throws -> CGImage {
        var iterator = frames.stream.makeAsyncIterator()
        guard let frame = try await iterator.next() else { throw CaptureFailure.noFrame }
        return frame
    }
}

@MainActor
private final class CaptureSourcePicker: NSObject, SCContentSharingPickerObserver {
    private var continuation: CheckedContinuation<SCContentFilter?, Error>?

    func chooseWindow() async throws -> SCContentFilter? {
        let picker = SCContentSharingPicker.shared
        let style: SCShareableContentStyle = .window
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow]
        if let identifier = Bundle.main.bundleIdentifier {
            configuration.excludedBundleIDs = [identifier]
        }
        picker.defaultConfiguration = configuration

        picker.add(self)
        picker.isActive = true
        defer {
            picker.remove(self)
        }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            picker.present(using: style)
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in finish(.success(nil)) }
    }

    nonisolated func contentSharingPicker(
        _ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?
    ) {
        Task { @MainActor in finish(.success(filter)) }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        Task { @MainActor in finish(.failure(error)) }
    }

    private func finish(_ result: sending Result<SCContentFilter?, Error>) {
        let pending = continuation
        continuation = nil
        pending?.resume(with: result)
    }
}

enum CaptureFailure: LocalizedError, Equatable {
    case noDisplay, noFrame, missingOutput(Int32), invalidPNG

    var errorDescription: String? {
        switch self {
        case .noDisplay: "macOS did not make a display available for capture."
        case .noFrame: "No image arrived from the selected window or display. Keep it visible and try again."
        case .missingOutput(let code): "macOS did not create a recording (exit \(code)). Check screen recording permissions and try again."
        case .invalidPNG: "FrameCapture could not encode the screenshot as PNG."
        }
    }
}

final class RegionWindow: NSWindow, NSWindowDelegate {
    private var pendingSelection: CheckedContinuation<CGRect?, Never>?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if pendingSelection != nil, event.type == .keyDown, event.charactersIgnoringModifiers == "\u{1B}" {
            finishSelection(nil)
            return
        }
        super.sendEvent(event)
    }

    func selectRegion() async -> CGRect? {
        delegate = self
        defer {
            delegate = nil
            close()
        }
        return await withCheckedContinuation { continuation in
            pendingSelection = continuation
            NSApp.activate()
            makeKeyAndOrderFront(nil)
        }
    }

    func finishSelection(_ region: CGRect?) {
        let continuation = pendingSelection
        pendingSelection = nil
        continuation?.resume(returning: region)
    }

    func windowDidResignKey(_ notification: Notification) {
        finishSelection(nil)
    }

    func windowWillClose(_ notification: Notification) {
        finishSelection(nil)
    }
}

private final class RegionSelector: NSView {
    private var snapshot: NSImage?
    private var start: CGPoint?
    private var selection: CGRect?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    static func select(on screen: NSScreen, snapshot: CGImage) async -> CGRect? {
        let panel = RegionWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let view = RegionSelector(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.snapshot = NSImage(cgImage: snapshot, size: screen.frame.size)
        panel.contentView = view
        panel.makeFirstResponder(view)
        return await panel.selectRegion()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        snapshot?.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        let shade = NSBezierPath(rect: bounds)
        shade.windingRule = .evenOdd
        if let selection { shade.appendRect(selection) }
        NSColor.black.withAlphaComponent(0.30).setFill()
        shade.fill()
        if let selection {
            NSColor.white.setStroke()
            NSBezierPath(rect: selection.insetBy(dx: 0.5, dy: 0.5)).stroke()
            drawDimensionPill(for: selection)
        }
    }

    private func drawDimensionPill(for rect: CGRect) {
        let scale = window?.backingScaleFactor ?? 2
        let w = Int((rect.width * scale).rounded())
        let h = Int((rect.height * scale).rounded())
        guard w > 0, h > 0 else { return }
        let label = "\(w) × \(h)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let textSize = label.size(withAttributes: attrs)
        let pillSize = CGSize(width: textSize.width + 14, height: textSize.height + 8)
        let x = min(bounds.maxX - pillSize.width - 8, max(8, rect.maxX - pillSize.width))
        let y = rect.maxY + 8 + pillSize.height <= bounds.maxY ? rect.maxY + 8 : max(8, rect.minY - pillSize.height - 8)
        let pillRect = CGRect(origin: CGPoint(x: x, y: y), size: pillSize)
        let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: pillSize.height / 2, yRadius: pillSize.height / 2)
        NSColor.black.withAlphaComponent(0.68).setFill()
        pillPath.fill()
        NSColor.white.withAlphaComponent(0.28).setStroke()
        pillPath.lineWidth = 0.75
        pillPath.stroke()
        label.draw(
            at: CGPoint(x: pillRect.minX + 7, y: pillRect.minY + 4),
            withAttributes: attrs
        )
    }

    override func mouseDown(with event: NSEvent) { start = point(of: event) }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let p = point(of: event)
        selection = CGRect(x: min(p.x, start.x), y: min(p.y, start.y),
                           width: abs(p.x - start.x), height: abs(p.y - start.y)).integral.intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        if let selection, selection.width < 2 || selection.height < 2 { self.selection = nil }
        (window as? RegionWindow)?.finishSelection(selection)
    }

    override func cancelOperation(_ sender: Any?) {
        (window as? RegionWindow)?.finishSelection(nil)
    }

    private func point(of event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
}
