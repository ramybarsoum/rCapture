import AppKit
import CoreText
import SwiftUI

enum MarkKind: String, CaseIterable, Identifiable {
    case line = "Line", arrow = "Arrow", rectangle = "Box", redact = "Redact", text = "Text"
    var id: Self { self }
}

struct MarkupTextColor: Equatable {
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat

    static let white = Self(red: 1, green: 1, blue: 1)
    static let purple = Self(red: 64 / 255, green: 51 / 255, blue: 130 / 255)
    static let black = Self(red: 0, green: 0, blue: 0)

    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
    var color: Color { Color(cgColor: cgColor) }

    var background: Self {
        let purple = Self.purple.luminance
        let contrast = (max(luminance, purple) + 0.05) / (min(luminance, purple) + 0.05)
        return contrast >= 4.5 ? .purple : luminance > 0.179 ? .black : .white
    }

    private var luminance: CGFloat {
        func linear(_ channel: CGFloat) -> CGFloat {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}

struct MarkupTextFont: Equatable {
    let name: String
    let postScriptName: String

    static let standard = Self(name: "Helvetica Bold", postScriptName: "Helvetica-Bold")
}

struct ImageMark: Equatable {
    let id = UUID()
    let kind: MarkKind
    var start: CGPoint
    var end: CGPoint
    var text = ""
    var textSize: Int? = nil
    var textColor = MarkupTextColor.white
    var textFont = MarkupTextFont.standard
    var textBackground = true
    var connectorStart: CGPoint? = nil
    var connectorSource: UUID? = nil
    var connectorSide: BoxSide? = nil

    func points(in size: CGSize) -> (CGPoint, CGPoint) {
        (CGPoint(x: start.x * size.width, y: start.y * size.height),
         CGPoint(x: end.x * size.width, y: end.y * size.height))
    }

    func path(in size: CGSize) -> Path {
        let (a, b) = points(in: size)
        if kind == .arrow {
            return Path(MarkupRenderer.arrowPath(from: a, to: b, width: size.width))
        }
        if kind == .line {
            return Path { path in
                path.move(to: a)
                path.addLine(to: b)
            }
        }
        return Path(rect(in: size))
    }

    func rect(in size: CGSize) -> CGRect {
        let (a, b) = points(in: size)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    func displayPath(pixels: CGSize, canvas: CGSize) -> Path {
        path(in: pixels).applying(CGAffineTransform(scaleX: canvas.width / pixels.width,
                                                  y: canvas.height / pixels.height))
    }

    func bounds(pixels: CGSize, canvas: CGSize) -> CGRect {
        if kind != .text { return rect(in: canvas) }
        return MarkupRenderer.textBounds(for: self, size: pixels).applying(
            CGAffineTransform(scaleX: canvas.width / pixels.width, y: canvas.height / pixels.height)
        )
    }

    func moved(by translation: CGSize, canvas: CGSize, pixels: CGSize) -> ImageMark {
        let bounds = bounds(pixels: pixels, canvas: canvas)
        let dx = min(canvas.width - bounds.maxX, max(-bounds.minX, translation.width)) / canvas.width
        let dy = min(canvas.height - bounds.maxY, max(-bounds.minY, translation.height)) / canvas.height
        var moved = self
        if kind == .text {
            let origin = CGPoint(x: bounds.minX / canvas.width, y: bounds.minY / canvas.height)
            moved.start = CGPoint(x: origin.x + dx, y: origin.y + dy)
            moved.end = moved.start
        } else {
            moved.start = CGPoint(x: start.x + dx, y: start.y + dy)
            moved.end = CGPoint(x: end.x + dx, y: end.y + dy)
        }
        return moved
    }

}

enum MarkupRenderer {
    static func render(_ original: CGImage, marks: [ImageMark]) throws -> CGImage {
        let size = CGSize(width: original.width, height: original.height)
        guard let context = CGContext(
            data: nil, width: original.width, height: original.height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw CocoaError(.fileWriteUnknown) }

        context.draw(original, in: CGRect(origin: .zero, size: size))
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        draw(marks, in: context, size: size)
        guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }

    private static let strokeColor = CGColor(red: 0.97, green: 0.32, blue: 0.12, alpha: 1)

    static func connectorPath(for mark: ImageMark, size: CGSize) -> CGPath? {
        guard let origin = mark.connectorStart else { return nil }
        let start = CGPoint(x: origin.x * size.width, y: origin.y * size.height)
        let bounds = mark.kind == .text ? textBounds(for: mark, size: size) : mark.rect(in: size)
        let dx = bounds.midX - start.x
        let dy = bounds.midY - start.y
        let length = hypot(dx, dy)
        guard length > 0, !bounds.contains(start) else { return nil }

        let edge = min(bounds.width / 2 / abs(dx), bounds.height / 2 / abs(dy))
        let tip = CGPoint(x: bounds.midX - dx * edge, y: bounds.midY - dy * edge)
        guard hypot(tip.x - start.x, tip.y - start.y) > 1 else { return nil }
        guard let side = mark.connectorSide else { return arrowPath(from: start, to: tip, width: size.width) }
        return curvedArrow(from: start, to: tip, side: side, width: size.width)
    }

    static func arrowPath(from start: CGPoint, to tip: CGPoint, width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: start)
        path.addLine(to: tip)
        addArrowhead(to: path, from: start, tip: tip, width: width)
        return path
    }

    static func curvedArrow(from start: CGPoint, to tip: CGPoint, side: BoxSide, width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let dx = tip.x - start.x
        let dy = tip.y - start.y
        let length = hypot(dx, dy)
        guard length > 1 else { return path }

        let direction = side.direction
        let reach = length * 0.45
        let bow = min(length * 0.2, width * 0.026)
        let first = CGPoint(x: start.x + direction.x * reach, y: start.y + direction.y * reach)
        let second = CGPoint(x: tip.x - dx * 0.3 - direction.y * bow,
                             y: tip.y - dy * 0.3 + direction.x * bow)
        path.move(to: start)
        path.addCurve(to: tip, control1: first, control2: second)
        addArrowhead(to: path, from: second, tip: tip, width: width)
        return path
    }

    private static func addArrowhead(to path: CGMutablePath, from start: CGPoint, tip: CGPoint, width: CGFloat) {
        let dx = tip.x - start.x
        let dy = tip.y - start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return }
        let head = min(length * 0.5, max(9, width * 0.015))
        let unit = CGPoint(x: dx / length, y: dy / length)
        let base = CGPoint(x: tip.x - unit.x * head, y: tip.y - unit.y * head)
        let halfWidth = head * 0.48
        path.move(to: CGPoint(x: base.x - unit.y * halfWidth, y: base.y + unit.x * halfWidth))
        path.addLine(to: tip)
        path.addLine(to: CGPoint(x: base.x + unit.y * halfWidth, y: base.y - unit.x * halfWidth))
    }

    static func drawConnector(_ mark: ImageMark, in context: CGContext, size: CGSize) {
        guard let path = connectorPath(for: mark, size: size) else { return }
        context.saveGState()
        context.setStrokeColor(strokeColor)
        context.setLineWidth(max(2, size.width * 0.004))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }

    static func draw(_ marks: [ImageMark], in context: CGContext, size: CGSize) {
        for mark in marks {
            drawConnector(mark, in: context, size: size)
            context.saveGState()
            switch mark.kind {
            case .text:
                let label = label(for: mark, size: size)
                if mark.textBackground {
                    context.setFillColor(mark.textColor.background.cgColor)
                    context.addPath(CGPath(roundedRect: label.rect, cornerWidth: label.padding / 2,
                                           cornerHeight: label.padding / 2, transform: nil))
                    context.fillPath()
                }
                context.translateBy(x: label.rect.minX + label.padding,
                                    y: label.rect.minY + label.padding + label.ascent)
                context.scaleBy(x: 1, y: -1)
                context.textMatrix = .identity
                context.textPosition = .zero
                CTLineDraw(label.line, context)
            case .redact:
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.setShouldAntialias(false)
                context.addPath(mark.path(in: size).cgPath)
                context.fillPath()
            case .line, .arrow, .rectangle:
                context.setStrokeColor(strokeColor)
                context.setLineWidth(max(2, size.width * 0.004))
                context.setLineCap(.round)
                context.addPath(mark.path(in: size).cgPath)
                context.strokePath()
            }
            context.restoreGState()
        }
    }

    static func textBounds(for mark: ImageMark, size: CGSize) -> CGRect {
        label(for: mark, size: size).rect
    }

    static func defaultTextSize(for size: CGSize) -> Int {
        max(1, Int(min(size.height / 3, max(18, size.width * 0.027)).rounded()))
    }

    private static func label(
        for mark: ImageMark, size: CGSize
    ) -> (line: CTLine, rect: CGRect, padding: CGFloat, ascent: CGFloat) {
        let fontSize = CGFloat(mark.textSize ?? defaultTextSize(for: size))
        let padding = mark.textBackground ? max(1, fontSize / 3) : 0
        let font = CTFontCreateWithName(mark.textFont.postScriptName as CFString, fontSize, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): mark.textColor.cgColor
        ]
        let text = mark.text.isEmpty ? "Text" : mark.text
        let fullLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        let maxWidth = max(1, size.width - padding * 2)
        let line = CTLineCreateTruncatedLine(fullLine, maxWidth, .end, ellipsis) ?? fullLine
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = min(size.width, CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil)) + 2 * padding)
        let height = min(size.height, ascent + descent + 2 * padding)
        let origin = mark.points(in: size).0
        let rect = CGRect(x: min(origin.x, size.width - width), y: min(origin.y, size.height - height),
                          width: width, height: height)
        return (line, rect, padding, ascent)
    }
}

enum BoxSide: String, CaseIterable {
    case top, right, bottom, left

    func midpoint(of box: CGRect) -> CGPoint {
        switch self {
        case .top: CGPoint(x: box.midX, y: box.minY)
        case .right: CGPoint(x: box.maxX, y: box.midY)
        case .bottom: CGPoint(x: box.midX, y: box.maxY)
        case .left: CGPoint(x: box.minX, y: box.midY)
        }
    }

    var direction: CGPoint {
        switch self {
        case .top: CGPoint(x: 0, y: -1)
        case .right: CGPoint(x: 1, y: 0)
        case .bottom: CGPoint(x: 0, y: 1)
        case .left: CGPoint(x: -1, y: 0)
        }
    }

    func connectedMark(_ kind: MarkKind, from box: ImageMark, at drop: CGPoint) -> ImageMark {
        let rect = box.rect(in: CGSize(width: 1, height: 1))
        let anchor = midpoint(of: rect)
        if kind == .text {
            return ImageMark(kind: .text, start: drop, end: drop, textColor: .black,
                             textBackground: false, connectorStart: anchor,
                             connectorSource: box.id, connectorSide: self)
        }
        let dx = drop.x - anchor.x
        let dy = drop.y - anchor.y
        let horizontal = abs(dx) >= abs(dy)
        let x = drop.x - rect.width * (horizontal ? (dx < 0 ? 1 : 0) : 0.5)
        let y = drop.y - rect.height * (horizontal ? 0.5 : (dy < 0 ? 1 : 0))
        let start = CGPoint(x: min(1 - rect.width, max(0, x)), y: min(1 - rect.height, max(0, y)))
        return ImageMark(kind: .rectangle, start: start,
                         end: CGPoint(x: start.x + rect.width, y: start.y + rect.height),
                         connectorStart: anchor, connectorSource: box.id, connectorSide: self)
    }

}

enum MarkupHandle: Hashable {
    case start, end, topLeft, topRight, bottomLeft, bottomRight
    case top, right, bottom, left

    static let corners: [Self] = [.topLeft, .topRight, .bottomLeft, .bottomRight]
    static let edges: [Self] = [.top, .right, .bottom, .left]

    var cursor: NSCursor {
        switch self {
        case .left, .right: .resizeLeftRight
        case .top, .bottom: .resizeUpDown
        default: .crosshair
        }
    }

    func point(for mark: ImageMark, canvas: CGSize) -> CGPoint {
        let rect = mark.rect(in: canvas)
        switch self {
        case .start: return mark.points(in: canvas).0
        case .end: return mark.points(in: canvas).1
        case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .top: return BoxSide.top.midpoint(of: rect)
        case .right: return BoxSide.right.midpoint(of: rect)
        case .bottom: return BoxSide.bottom.midpoint(of: rect)
        case .left: return BoxSide.left.midpoint(of: rect)
        }
    }

    func resized(_ mark: ImageMark, to point: CGPoint, minimum: CGSize = .zero) -> ImageMark {
        var updated = mark
        let unit = CGSize(width: 1, height: 1)
        let rect = mark.rect(in: unit)
        switch self {
        case .start:
            updated.start = point
        case .end:
            updated.end = point
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            let opposite: Self
            switch self {
            case .topLeft: opposite = .bottomRight
            case .topRight: opposite = .bottomLeft
            case .bottomLeft: opposite = .topRight
            default: opposite = .topLeft
            }
            updated.start = point
            updated.end = opposite.point(for: mark, canvas: unit)
        case .top, .right, .bottom, .left:
            updated.start = rect.origin
            updated.end = CGPoint(x: rect.maxX, y: rect.maxY)
            switch self {
            case .top: updated.start.y = min(point.y, rect.maxY - min(rect.height, minimum.height))
            case .right: updated.end.x = max(point.x, rect.minX + min(rect.width, minimum.width))
            case .bottom: updated.end.y = max(point.y, rect.minY + min(rect.height, minimum.height))
            case .left: updated.start.x = min(point.x, rect.maxX - min(rect.width, minimum.width))
            default: break
            }
        }
        return updated
    }
}

extension ImageMark {
    var resizeHandles: [MarkupHandle] {
        switch kind {
        case .rectangle, .redact: MarkupHandle.corners + MarkupHandle.edges
        case .line, .arrow: [.start, .end]
        case .text: []
        }
    }

    func resizeHandle(at point: CGPoint, in canvas: CGSize) -> MarkupHandle? {
        let candidates = resizeHandles.filter { !MarkupHandle.edges.contains($0) }
        if let near = candidates.map({ handle in
            let corner = handle.point(for: self, canvas: canvas)
            return (handle, hypot(corner.x - point.x, corner.y - point.y))
        }).min(by: { $0.1 < $1.1 }), near.1 <= 9 {
            return near.0
        }
        guard kind == .rectangle || kind == .redact else { return nil }
        let rect = rect(in: canvas)
        let horizontal = (rect.minX...rect.maxX).contains(point.x)
        let vertical = (rect.minY...rect.maxY).contains(point.y)
        let distances: [(MarkupHandle, CGFloat)] = [
            (.top, horizontal ? abs(point.y - rect.minY) : .infinity),
            (.right, vertical ? abs(point.x - rect.maxX) : .infinity),
            (.bottom, horizontal ? abs(point.y - rect.maxY) : .infinity),
            (.left, vertical ? abs(point.x - rect.minX) : .infinity)
        ]
        guard let edge = distances.min(by: { $0.1 < $1.1 }), edge.1 <= 6 else { return nil }
        return edge.0
    }
}

@MainActor @Observable
final class MarkupSession {
    struct TextDraft {
        var mark: ImageMark
        let index: Int?
        let pixels: CGSize
    }

    var kind: MarkKind = .rectangle
    var selectedID: UUID?
    private(set) var marks: [ImageMark] = []
    private(set) var draft: TextDraft?
    var failure: String?
    private var history: [[ImageMark]] = []

    var text: String {
        get { draft?.mark.text ?? "" }
        set { draft?.mark.text = newValue }
    }

    var textSize: Int {
        get {
            guard let draft else { return 18 }
            return draft.mark.textSize ?? MarkupRenderer.defaultTextSize(for: draft.pixels)
        }
        set { draft?.mark.textSize = min(256, max(8, newValue)) }
    }

    var textColor: Color {
        get { (draft?.mark.textColor ?? .white).color }
        set {
            guard let color = NSColor(newValue).usingColorSpace(.sRGB) else { return }
            draft?.mark.textColor = MarkupTextColor(red: color.redComponent, green: color.greenComponent,
                                                   blue: color.blueComponent)
        }
    }

    var textFont: MarkupTextFont {
        get { draft?.mark.textFont ?? .standard }
        set { draft?.mark.textFont = newValue }
    }

    var textBackground: Bool {
        get { draft?.mark.textBackground ?? true }
        set { draft?.mark.textBackground = newValue }
    }

    var selectedMark: ImageMark? {
        marks.first { $0.id == selectedID }
    }

    func mark(at point: CGPoint, canvas: CGSize, pixels: CGSize) -> ImageMark? {
        marks.last { mark in
            switch mark.kind {
            case .line, .arrow:
                return mark.displayPath(pixels: pixels, canvas: canvas).cgPath.copy(strokingWithWidth: 14, lineCap: .round,
                                                        lineJoin: .round, miterLimit: 1).contains(point)
            case .rectangle, .redact, .text:
                return mark.bounds(pixels: pixels, canvas: canvas).insetBy(dx: -3, dy: -3).contains(point)
            }
        }
    }

    func preview(replacing mark: ImageMark) -> [ImageMark] {
        marks.map { item in
            if item.id == mark.id { return mark }
            guard item.connectorSource == mark.id, let side = item.connectorSide else { return item }
            var updated = item
            updated.connectorStart = side.midpoint(of: mark.rect(in: CGSize(width: 1, height: 1)))
            return updated
        }
    }

    func replace(_ mark: ImageMark) {
        guard marks.contains(where: { $0.id == mark.id }) else { return }
        selectedID = mark.id
        commit(preview(replacing: mark))
    }

    func deleteSelected() {
        finishText()
        guard let selectedID else { return }
        self.selectedID = nil
        let remaining = marks.filter { $0.id != selectedID }.map { item in
            guard item.connectorSource == selectedID else { return item }
            var disconnected = item
            disconnected.connectorSource = nil
            disconnected.connectorSide = nil
            disconnected.connectorStart = nil
            return disconnected
        }
        commit(remaining)
    }

    var visibleMarks: [ImageMark] {
        marks.enumerated().filter { $0.offset != draft?.index }.map(\.element)
    }

    var finishedMarks: [ImageMark] {
        guard let draft else { return marks }
        var result = marks
        let isEmpty = draft.mark.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let index = draft.index {
            if isEmpty {
                result.remove(at: index)
            } else {
                result[index] = draft.mark
            }
        } else if !isEmpty {
            result.append(draft.mark)
        }
        return result
    }

    var canUndo: Bool { !history.isEmpty || draft != nil }

    func addOrSelectText(at point: CGPoint, pixels: CGSize) {
        finishText()
        let location = CGPoint(x: point.x * pixels.width, y: point.y * pixels.height)
        if let index = marks.indices.last(where: {
            marks[$0].kind == .text && MarkupRenderer.textBounds(for: marks[$0], size: pixels).contains(location)
        }) {
            draft = TextDraft(mark: marks[index], index: index, pixels: pixels)
        } else {
            addText(at: point, pixels: pixels)
        }
    }

    func addText(at point: CGPoint, pixels: CGSize) {
        finishText()
        selectedID = nil
        draft = TextDraft(mark: ImageMark(kind: .text, start: point, end: point), index: nil, pixels: pixels)
    }

    func editText(_ mark: ImageMark, pixels: CGSize) {
        finishText()
        guard let index = marks.firstIndex(where: { $0.id == mark.id }), marks[index].kind == .text else { return }
        selectedID = mark.id
        draft = TextDraft(mark: marks[index], index: index, pixels: pixels)
    }

    func finishText(keepSelected: Bool = false) {
        guard let draft else { return }
        let updated = finishedMarks
        let hasText = !draft.mark.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        self.draft = keepSelected && hasText
            ? TextDraft(mark: draft.mark, index: draft.index ?? marks.count, pixels: draft.pixels)
            : nil
        selectedID = hasText ? draft.mark.id : nil
        commit(updated)
    }

    func connect(_ kind: MarkKind, to box: ImageMark, side: BoxSide, at drop: CGPoint, pixels: CGSize) {
        finishText()
        let mark = side.connectedMark(kind, from: box, at: drop)
        if kind == .text {
            self.kind = .text
            selectedID = mark.id
            draft = TextDraft(mark: mark, index: nil, pixels: pixels)
        } else {
            add(mark)
        }
    }

    func moveText(to point: CGPoint) {
        draft?.mark.start = point
        draft?.mark.end = point
    }

    func add(_ mark: ImageMark) {
        finishText()
        selectedID = mark.id
        commit(marks + [mark])
    }

    func undo() {
        if draft != nil && marks == finishedMarks {
            draft = nil
            if history.isEmpty { return }
        }
        finishText()
        if let previous = history.popLast() {
            marks = previous
            if selectedMark == nil { selectedID = nil }
        }
    }

    private func commit(_ updated: [ImageMark]) {
        guard updated != marks else { return }
        history.append(marks)
        marks = updated
    }
}

struct InlineMarkupBar: View {
    @Bindable var session: MarkupSession
    let cancel: () -> Void
    let save: () -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Picker("Markup tool", selection: Binding(get: { session.kind }, set: { kind in
                    session.finishText()
                    session.kind = kind
                })) {
                    ForEach(MarkKind.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize(horizontal: true, vertical: false)
                .help("Click a mark to select it. Drag a side or handle to resize. Hold Option to add over an existing mark.")
                if session.draft != nil {
                    HStack(spacing: 4) {
                        TextField("Text size", value: $session.textSize, format: .number)
                            .labelsHidden()
                            .monospacedDigit()
                            .frame(width: 42)
                            .help("Text size in pixels")
                        Text("px").foregroundStyle(CaptureTheme.muted)
                        Stepper("Adjust text size", value: $session.textSize, in: 8...256)
                            .labelsHidden()
                            .accessibilityValue("\(session.textSize) pixels")
                    }
                    MarkupFontControl(selection: $session.textFont)
                    MarkupColorControl(selection: $session.textColor)
                    Toggle("Background", isOn: $session.textBackground)
                        .toggleStyle(.checkbox)
                        .help("Show a background behind the text")
                }
                Button("Delete mark", systemImage: "trash", action: session.deleteSelected)
                    .labelStyle(.iconOnly)
                    .disabled(session.selectedMark == nil || session.draft != nil)
                Button("Undo", action: session.undo).disabled(!session.canUndo)
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save Copy", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(session.finishedMarks.isEmpty)
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 8)
        }
        .frame(height: 40)
        .background(CaptureTheme.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(CaptureTheme.border).allowsHitTesting(false)
        }
    }
}

struct MarkupFontControl: View {
    @Binding var selection: MarkupTextFont
    @State private var showingFonts = false
    @State private var query = ""

    private static let families = NSFontManager.shared.availableFontFamilies.sorted {
        $0.localizedStandardCompare($1) == .orderedAscending
    }

    private var matchingFamilies: [String] {
        let names = Self.families
        return query.isEmpty ? names : names.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        Button {
            query = ""
            showingFonts.toggle()
        } label: {
            Text(selection.name)
                .lineLimit(1)
                .frame(width: 108, alignment: .leading)
        }
        .accessibilityLabel("Text font")
        .accessibilityValue(selection.name)
        .popover(isPresented: $showingFonts, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Search fonts", text: $query)
                List {
                    if query.isEmpty || MarkupTextFont.standard.name.localizedCaseInsensitiveContains(query) {
                        Button(MarkupTextFont.standard.name) { choose(.standard) }
                            .buttonStyle(.plain)
                    }
                    ForEach(matchingFamilies, id: \.self) { family in
                        Button(family) {
                            let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 13)
                            if let font {
                                choose(MarkupTextFont(name: family, postScriptName: font.fontName))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(height: 210)
            }
            .padding(12)
            .frame(width: 250)
        }
    }

    private func choose(_ font: MarkupTextFont) {
        selection = font
        showingFonts = false
    }
}

struct MarkupColorControl: View {
    @Binding var selection: Color
    @State private var showingColors = false

    private let presets: [(name: String, color: MarkupTextColor)] = [
        ("White", .white),
        ("Black", .black),
        ("Purple", MarkupTextColor(red: 113 / 255, green: 112 / 255, blue: 1)),
        ("Red", MarkupTextColor(red: 1, green: 0, blue: 0)),
        ("Yellow", MarkupTextColor(red: 1, green: 209 / 255, blue: 102 / 255)),
        ("Blue", MarkupTextColor(red: 20 / 255, green: 115 / 255, blue: 230 / 255))
    ]

    var body: some View {
        Button {
            showingColors.toggle()
        } label: {
            HStack(spacing: 4) {
                Circle().fill(selection).strokeBorder(CaptureTheme.border).frame(width: 12, height: 12)
                Text("Color")
            }
        }
        .accessibilityLabel("Text color")
        .popover(isPresented: $showingColors, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(presets, id: \.name) { preset in
                        Button {
                            selection = preset.color.color
                            showingColors = false
                        } label: {
                            Circle().fill(preset.color.color)
                                .strokeBorder(CaptureTheme.border)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(preset.name)
                        .help(preset.name)
                    }
                }
                ColorPicker("Custom color", selection: $selection, supportsOpacity: false)
            }
            .padding(12)
        }
    }
}

struct MarkupCanvas: View {
    let session: MarkupSession
    let pixels: CGSize
    private enum DragAction {
        case move(ImageMark)
        case resize(ImageMark, MarkupHandle)
        case draw(MarkKind)
    }

    @State private var pending: ImageMark?
    @State private var dragAction: DragAction?
    @State private var hoveredBox: ImageMark?
    private struct ConnectionDrag {
        let box: ImageMark
        let side: BoxSide
        var end: CGPoint
    }

    @State private var connection: ConnectionDrag?
    @State private var choosingDestination = false
    private let connectionOffset: CGFloat = 16
    private let connectionHitRadius: CGFloat = 8

    var body: some View {
        GeometryReader { layout in
            let size = layout.size
            drawingSurface(in: size)
                .overlay(alignment: .topLeading) {
                    if session.draft == nil, !choosingDestination {
                        if let mark = pending ?? session.selectedMark {
                            selection(for: mark, in: size)
                        }
                        if pending == nil, let box = connection?.box ?? hoveredBox ?? session.selectedMark,
                           box.kind == .rectangle, session.marks.contains(box) {
                            connectorDots(for: box, in: size)
                        }
                    }
                }
                .overlay {
                    if choosingDestination, let connection {
                        destinationChoices(for: connection, in: size)
                    } else if let draft = session.draft {
                        OnImageTextField(session: session, imageSize: size, pixels: pixels, draft: draft)
                            .id(draft.mark.id)
                    }
                }
                .coordinateSpace(name: "markupCanvas")
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        updateCursor(at: point, in: size)
                        guard connection == nil else { return }
                        let reach = connectionOffset + connectionHitRadius
                        hoveredBox = session.marks.last { mark in
                            mark.kind == .rectangle && mark.rect(in: size).insetBy(dx: -reach, dy: -reach).contains(point)
                        }
                    case .ended:
                        if dragAction == nil && connection == nil { NSCursor.arrow.set() }
                        if connection == nil { hoveredBox = nil }
                    }
                }
                .onDisappear { NSCursor.arrow.set() }
        }
    }

    private func updateCursor(at point: CGPoint, in size: CGSize) {
        if case .resize(_, let handle) = dragAction {
            handle.cursor.set()
        } else if connection != nil && !choosingDestination {
            NSCursor.crosshair.set()
        } else if let handle = session.selectedMark?.resizeHandle(at: point, in: size),
                  !NSEvent.modifierFlags.contains(.option) {
            handle.cursor.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    private func dismissConnection() {
        connection = nil
        choosingDestination = false
    }

    private func drawingSurface(in size: CGSize) -> some View {
        let tap = SpatialTapGesture(count: 2)
            .onEnded { value in
                dismissConnection()
                if let mark = session.mark(at: value.location, canvas: size, pixels: pixels), mark.kind == .text {
                    session.editText(mark, pixels: pixels)
                } else {
                    select(at: value.location, in: size)
                }
            }
            .exclusively(before: SpatialTapGesture().onEnded { value in
                select(at: value.location, in: size)
            })
        return artwork
            .highPriorityGesture(DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if dragAction == nil {
                        dismissConnection()
                        session.finishText()
                        let drawingOverMark = NSEvent.modifierFlags.contains(.option)
                        if !drawingOverMark, let selection = session.selectedMark,
                           let handle = selection.resizeHandle(at: value.startLocation, in: size) {
                            dragAction = .resize(selection, handle)
                            handle.cursor.set()
                        } else if !drawingOverMark,
                                  let mark = session.mark(at: value.startLocation, canvas: size, pixels: pixels) {
                            session.selectedID = mark.id
                            dragAction = .move(mark)
                        } else if session.kind != .text {
                            dragAction = .draw(session.kind)
                        }
                    }
                    pending = updatedMark(for: value, in: size)
                }
                .onEnded { value in
                    if let mark = updatedMark(for: value, in: size) {
                        switch dragAction {
                        case .move, .resize:
                            session.replace(mark)
                            if mark.kind == .rectangle { hoveredBox = mark }
                        case .draw:
                            session.add(mark)
                            if mark.kind == .rectangle { hoveredBox = mark }
                        case nil: break
                        }
                    }
                    dragAction = nil
                    pending = nil
                }
                .exclusively(before: tap))
    }

    private func select(at point: CGPoint, in size: CGSize) {
        dismissConnection()
        session.finishText()
        let mark = session.mark(at: point, canvas: size, pixels: pixels)
        if session.kind == .text, mark == nil || NSEvent.modifierFlags.contains(.option) {
            session.addText(at: normalized(point, in: size), pixels: pixels)
        } else {
            session.selectedID = mark?.id
        }
        updateCursor(at: point, in: size)
    }

    private func updatedMark(for value: DragGesture.Value, in size: CGSize) -> ImageMark? {
        switch dragAction {
        case .move(let mark):
            return mark.moved(by: value.translation, canvas: size, pixels: pixels)
        case .resize(let mark, let handle):
            let origin = handle.point(for: mark, canvas: size)
            let point = CGPoint(x: origin.x + value.translation.width, y: origin.y + value.translation.height)
            return handle.resized(mark, to: normalized(point, in: size),
                                  minimum: CGSize(width: 4 / size.width, height: 4 / size.height))
        case .draw(let kind):
            return ImageMark(kind: kind, start: normalized(value.startLocation, in: size),
                             end: normalized(value.location, in: size))
        case nil:
            return nil
        }
    }

    private func selection(for mark: ImageMark, in size: CGSize) -> some View {
        let bounds = mark.bounds(pixels: pixels, canvas: size)
        let isLine = mark.kind == .arrow || mark.kind == .line
        return ZStack(alignment: .topLeading) {
            if isLine {
                mark.displayPath(pixels: pixels, canvas: size)
                    .stroke(CaptureTheme.accent.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .allowsHitTesting(false)
            } else {
                Rectangle().strokeBorder(CaptureTheme.accent, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .frame(width: bounds.width + 4, height: bounds.height + 4)
                    .position(x: bounds.midX, y: bounds.midY)
                    .allowsHitTesting(false)
            }
            ForEach(mark.resizeHandles, id: \.self) { handle in
                let point = handle.point(for: mark, canvas: size)
                Circle().fill(.white)
                    .overlay { Circle().strokeBorder(CaptureTheme.accent, lineWidth: 1.5) }
                    .frame(width: 8, height: 8)
                    .position(x: point.x, y: point.y)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func connectorDots(for box: ImageMark, in size: CGSize) -> some View {
        let rect = box.rect(in: size)
        let strokeWidth = max(2, pixels.width * 0.004) * size.width / pixels.width
        return ForEach(BoxSide.allCases, id: \.self) { side in
            let anchor = connectionDotPosition(for: side, rect: rect, canvas: size)
            Circle()
                .fill(CaptureTheme.accent)
                .frame(width: max(5, strokeWidth + 2), height: max(5, strokeWidth + 2))
                .frame(width: connectionHitRadius * 2, height: connectionHitRadius * 2)
                .contentShape(Rectangle())
                .accessibilityLabel("Drag a connection from the \(side.rawValue) side")
                .help("Drag to connect a box or text comment")
                .position(anchor)
                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("markupCanvas"))
                    .onChanged { value in
                        connection = ConnectionDrag(box: box, side: side, end: normalized(value.location, in: size))
                        NSCursor.crosshair.set()
                    }
                    .onEnded { value in
                        connection = ConnectionDrag(box: box, side: side, end: normalized(value.location, in: size))
                        connectionDragEnded(at: anchor, location: value.location)
                        NSCursor.arrow.set()
                    })
        }
    }

    private func connectionDragEnded(at anchor: CGPoint, location: CGPoint) {
        if hypot(location.x - anchor.x, location.y - anchor.y) < 10 {
            dismissConnection()
        } else {
            choosingDestination = true
        }
    }

    private func destinationChoices(for connection: ConnectionDrag, in size: CGSize) -> some View {
        let point = CGPoint(x: connection.end.x * size.width, y: connection.end.y * size.height)
        return HStack(spacing: 6) {
            Button("Box", systemImage: "rectangle") { finishConnection(.rectangle, from: connection) }
            Button("Text Comment", systemImage: "text.bubble") { finishConnection(.text, from: connection) }
        }
        .buttonStyle(.bordered)
        .padding(6)
        .background(CaptureTheme.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(CaptureTheme.border).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
        .fixedSize()
        .position(x: min(max(104, point.x), max(104, size.width - 104)),
                  y: point.y + 30 < size.height - 16 ? point.y + 30 : max(16, point.y - 30))
    }

    private func connectionDotPosition(for side: BoxSide, rect: CGRect, canvas: CGSize) -> CGPoint {
        let anchor = side.midpoint(of: rect)
        func offset(_ coordinate: CGFloat, toward: CGFloat, length: CGFloat) -> CGFloat {
            let limit = max(connectionHitRadius, length - connectionHitRadius)
            let outside = coordinate + toward * connectionOffset
            let position = (connectionHitRadius...limit).contains(outside)
                ? outside : coordinate - toward * connectionOffset
            return min(max(connectionHitRadius, position), limit)
        }
        switch side {
        case .top: return CGPoint(x: anchor.x, y: offset(anchor.y, toward: -1, length: canvas.height))
        case .right: return CGPoint(x: offset(anchor.x, toward: 1, length: canvas.width), y: anchor.y)
        case .bottom: return CGPoint(x: anchor.x, y: offset(anchor.y, toward: 1, length: canvas.height))
        case .left: return CGPoint(x: offset(anchor.x, toward: -1, length: canvas.width), y: anchor.y)
        }
    }

    private func finishConnection(_ kind: MarkKind, from connection: ConnectionDrag) {
        dismissConnection()
        hoveredBox = nil
        guard let source = session.marks.first(where: { $0.id == connection.box.id }) else { return }
        session.connect(kind, to: source, side: connection.side, at: connection.end, pixels: pixels)
    }

    private var artwork: some View {
        Rectangle()
            .fill(.clear)
            .overlay {
                Canvas { context, size in
                    context.withCGContext { graphics in
                        graphics.scaleBy(x: size.width / pixels.width, y: size.height / pixels.height)
                        let marks: [ImageMark]
                        if let pending, session.marks.contains(where: { $0.id == pending.id }) {
                            marks = session.preview(replacing: pending)
                        } else {
                            marks = session.visibleMarks + (pending.map { [$0] } ?? [])
                        }
                        MarkupRenderer.draw(marks, in: graphics, size: pixels)
                        if let draft = session.draft {
                            MarkupRenderer.drawConnector(draft.mark, in: graphics, size: pixels)
                        }
                        if let connection {
                            let origin = connection.side.midpoint(of: connection.box.rect(in: pixels))
                            let tip = CGPoint(x: connection.end.x * pixels.width, y: connection.end.y * pixels.height)
                            let path = MarkupRenderer.curvedArrow(from: origin, to: tip, side: connection.side, width: pixels.width)
                            graphics.setStrokeColor(NSColor(CaptureTheme.accent).cgColor)
                            graphics.setLineWidth(max(2, pixels.width * 0.004))
                            graphics.setLineCap(.round)
                            graphics.setLineJoin(.round)
                            graphics.addPath(path)
                            graphics.strokePath()
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
    }

    private func normalized(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: min(1, max(0, point.x / max(size.width, 1))),
                y: min(1, max(0, point.y / max(size.height, 1))))
    }
}

private struct OnImageTextField: View {
    @Bindable var session: MarkupSession
    let imageSize: CGSize
    let pixels: CGSize
    let draft: MarkupSession.TextDraft
    @FocusState private var focused: Bool
    @Namespace private var editorScope
    @State private var dragOrigin: ImageMark?

    var body: some View {
        let label = MarkupRenderer.textBounds(for: draft.mark, size: pixels)
        let imageScale = imageSize.width / max(1, pixels.width)
        let width = min(imageSize.width, max(178, label.width * imageScale + 45))
        let fontSize = max(12, CGFloat(session.textSize) * imageScale)
        let height = min(imageSize.height, max(32, fontSize * 1.4))
        let position = CGPoint(
            x: min(max(0, imageSize.width - width), label.minX * imageScale),
            y: min(max(0, imageSize.height - height), label.minY * imageScale)
        )
        HStack(spacing: 4) {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .frame(width: 25, height: height)
                .contentShape(Rectangle())
                .accessibilityLabel("Move text")
                .help("Drag to move text")
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        if dragOrigin == nil {
                            dragOrigin = draft.mark
                            if !session.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                session.finishText(keepSelected: true)
                            }
                        }
                        guard let dragOrigin else { return }
                        session.moveText(to: dragOrigin.moved(by: value.translation, canvas: imageSize, pixels: pixels).start)
                    }
                    .onEnded { _ in
                        dragOrigin = nil
                        if !session.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            session.finishText(keepSelected: true)
                        }
                    })
            TextField("Annotation text", text: $session.text)
                .textFieldStyle(.plain)
                .font(.custom(draft.mark.textFont.postScriptName, fixedSize: fontSize))
                .focused($focused)
                .onSubmit { session.finishText() }
                .accessibilityLabel("Annotation text")
            Button { session.finishText() } label: {
                Image(systemName: "checkmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Finish editing text")
            .padding(.trailing, 6)
        }
        .frame(width: width, height: height)
        .foregroundStyle(draft.mark.textColor.color)
        .background(draft.mark.textBackground ? draft.mark.textColor.background.color : .clear,
                    in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(CaptureTheme.accent).allowsHitTesting(false) }
        .position(x: position.x + width / 2, y: position.y + height / 2)
        .defaultFocus($focused, true, priority: .userInitiated)
        .focusScope(editorScope)
        .task(id: draft.mark.id) {
            await Task.yield()
            guard !Task.isCancelled else { return }
            focused = true
        }
    }
}
