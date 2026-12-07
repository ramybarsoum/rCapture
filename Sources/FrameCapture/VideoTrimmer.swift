import AppKit
import AVKit
import Combine

/// Lossless in-place screen recording trimmer powered by AVPlayerView's native QuickTime
/// trimming bar and AVAssetExportPresetPassthrough.
@MainActor
final class VideoTrimmer: NSObject, NSWindowDelegate {
    static let shared = VideoTrimmer()

    var onSaved: (URL) -> Void = { _ in }

    private var window: NSWindow?
    private var readyCancellable: AnyCancellable?

    func edit(_ url: URL, previewSize: CGSize = CGSize(width: 720, height: 450)) {
        window?.close()

        let item = AVPlayerItem(url: url)
        let playerView = AVPlayerView()
        playerView.player = AVPlayer(playerItem: item)
        playerView.controlsStyle = .inline

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.fittedWindowSize(for: previewSize)),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Trim \(url.lastPathComponent)"
        window.contentView = playerView
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        readyCancellable = item.publisher(for: \.status)
            .first { $0 != .unknown }
            .receive(on: RunLoop.main)
            .sink { [weak self, weak playerView] status in
                guard let self, let playerView, status == .readyToPlay, playerView.canBeginTrimming else { return }
                playerView.beginTrimming { result in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            if result == .okButton {
                                self.exportTrimmed(item, replacing: url)
                            }
                            self.window?.close()
                        }
                    }
                }
            }
    }

    private static func fittedWindowSize(for size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return CGSize(width: 720, height: 450) }
        let scale = min(760 / size.width, 540 / size.height)
        return CGSize(width: max(420, (size.width * scale).rounded()),
                      height: max(260, (size.height * scale).rounded()))
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        (window?.contentView as? AVPlayerView)?.player?.pause()
        readyCancellable = nil
        window = nil
    }

    private func exportTrimmed(_ item: AVPlayerItem, replacing target: URL) {
        let start = item.reversePlaybackEndTime.isValid ? item.reversePlaybackEndTime : .zero
        let end = item.forwardPlaybackEndTime.isValid ? item.forwardPlaybackEndTime : item.duration
        guard let session = AVAssetExportSession(asset: item.asset, presetName: AVAssetExportPresetPassthrough) else {
            NSSound.beep()
            return
        }
        let temp = target.deletingLastPathComponent()
            .appendingPathComponent(".trimming-\(UUID().uuidString)")
            .appendingPathExtension(target.pathExtension)
        let outputType: AVFileType = target.pathExtension.lowercased() == "mp4" ? .mp4 : .mov
        let range = CMTimeRange(start: start, end: end)
        session.outputURL = temp
        session.outputFileType = outputType
        session.timeRange = range

        let onSaved = self.onSaved
        Task {
            await session.export()
            let succeeded = session.status == .completed
                && (try? FileManager.default.replaceItemAt(target, withItemAt: temp)) != nil
            await MainActor.run {
                if succeeded {
                    onSaved(target)
                } else {
                    try? FileManager.default.removeItem(at: temp)
                    NSSound.beep()
                }
            }
        }
    }
}
