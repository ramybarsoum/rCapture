import AppKit
import QuartzCore

/// Animates newly captured screenshots flying in a smooth arc from where they were taken
/// straight into their glass shelf card, and animates discarded cards dropping away.
@MainActor
final class CaptureFlight {
    static let duration: CFTimeInterval = 0.55
    private static let arcHeight: CGFloat = 26

    private let window: NSWindow
    private let container = CALayer()
    private let glass = CALayer()
    private let photo = CALayer()

    private let from: CGRect
    private let to: CGRect
    private var falling = false
    private var duration: CFTimeInterval = CaptureFlight.duration
    private var startTime: CFTimeInterval = 0
    private var timer: Timer?
    private var completion: () -> Void = {}

    private static var active: [CaptureFlight] = []

    static var flightsInProgress: Int {
        active.filter { !$0.falling }.count
    }

    /// Reads macOS's `kMDItemScreenCaptureGlobalRect` xattr in AppKit screen coordinates.
    nonisolated static func screenCaptureRect(of url: URL) -> CGRect? {
        let name = "com.apple.metadata:kMDItemScreenCaptureGlobalRect"
        let data: Data? = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return nil }
            let size = getxattr(path, name, nil, 0, 0, 0)
            guard size > 0 else { return nil }
            var buffer = Data(count: size)
            let read = buffer.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, 0) }
            return read == size ? buffer : nil
        }
        guard let data,
              let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [NSNumber],
              values.count == 4 else { return nil }
        let x = CGFloat(truncating: values[0])
        let y = CGFloat(truncating: values[1])
        let w = CGFloat(truncating: values[2])
        let h = CGFloat(truncating: values[3])
        guard w > 2, h > 2 else { return nil }
        let mainHeight = MainActor.assumeIsolated { NSScreen.screens.first?.frame.maxY ?? 0 }
        guard mainHeight > 0 else { return nil }
        return CGRect(x: x, y: mainHeight - y - h, width: w, height: h)
    }

    static func fly(image: CGImage,
                    from: CGRect,
                    to: CGRect,
                    on screen: NSScreen,
                    completion: @escaping () -> Void) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, flightsInProgress < 2 else {
            completion()
            return
        }
        let flight = CaptureFlight(image: image, from: from, to: to, on: screen)
        active.append(flight)
        flight.completion = { [weak flight] in
            completion()
            active.removeAll { $0 === flight }
        }
        flight.run()
    }

    static func fall(image: CGImage, from card: CGRect, on screen: NSScreen) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let flight = CaptureFlight(image: image, from: card, to: card, on: screen)
        flight.falling = true
        flight.duration = 0.40
        active.append(flight)
        flight.completion = { [weak flight] in
            active.removeAll { $0 === flight }
        }
        flight.run()
    }

    private init(image: CGImage, from: CGRect, to: CGRect, on screen: NSScreen) {
        self.from = from
        self.to = to

        let window = NSWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let rootView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        rootView.wantsLayer = true
        window.contentView = rootView
        self.window = window

        container.shadowColor = NSColor.black.cgColor
        container.shadowOpacity = 0.24
        container.shadowRadius = 14
        container.shadowOffset = CGSize(width: 0, height: -6)

        glass.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.65).cgColor
        glass.borderColor = NSColor.white.withAlphaComponent(0.55).cgColor
        glass.borderWidth = 0.75
        glass.cornerCurve = .continuous

        photo.contents = image
        photo.contentsGravity = .resizeAspectFill
        photo.masksToBounds = true
        photo.cornerCurve = .continuous

        container.addSublayer(glass)
        container.addSublayer(photo)
        rootView.layer?.addSublayer(container)
    }

    private func run() {
        window.orderFrontRegardless()
        startTime = CACurrentMediaTime()
        updateFrame(progress: 0)
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func step() {
        let elapsed = CACurrentMediaTime() - startTime
        let t = min(1, max(0, elapsed / duration))
        updateFrame(progress: t)
        if t >= 1 {
            timer?.invalidate()
            timer = nil
            window.orderOut(nil)
            completion()
        }
    }

    private func updateFrame(progress t: Double) {
        let origin = window.frame.origin
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if falling {
            let ease = CGFloat(t * t)
            let rect = from.offsetBy(dx: -origin.x, dy: -origin.y - 220 * ease)
            container.frame = rect
            glass.frame = container.bounds
            glass.cornerRadius = GlassFrameMetrics.radius
            photo.frame = container.bounds.insetBy(dx: GlassFrameMetrics.inset, dy: GlassFrameMetrics.inset)
            photo.cornerRadius = GlassFrameMetrics.innerRadius
            container.opacity = Float(1 - t)
            container.transform = CATransform3DMakeScale(1 - 0.12 * ease, 1 - 0.12 * ease, 1)
        } else {
            // Smooth cubic ease-out with gentle upward arc
            let inv = 1 - t
            let ease = CGFloat(1 - inv * inv * inv)
            let arc = CGFloat(sin(t * .pi)) * Self.arcHeight

            let x = from.minX + (to.minX - from.minX) * ease - origin.x
            let y = from.minY + (to.minY - from.minY) * ease + arc - origin.y
            let w = from.width + (to.width - from.width) * ease
            let h = from.height + (to.height - from.height) * ease

            let inset = GlassFrameMetrics.inset * ease
            let radius = GlassFrameMetrics.radius * ease

            container.frame = CGRect(x: x, y: y, width: w, height: h)
            glass.frame = container.bounds
            glass.cornerRadius = radius
            glass.opacity = Float(ease)
            photo.frame = container.bounds.insetBy(dx: inset, dy: inset)
            photo.cornerRadius = max(0, radius - inset)
        }

        CATransaction.commit()
    }
}
