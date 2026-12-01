import AppKit
import Foundation
import UserNotifications

@MainActor
final class DockAndNotificationManager {
    static let shared = DockAndNotificationManager()

    private var unseenCompletedCount = 0
    private var lastDisplayedProgress: Double?
    private var activeObserver: NSObjectProtocol?
    private var didSetup = false

    private lazy var dockProgressView: DockTileProgressView = {
        DockTileProgressView(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
    }()

    private init() {}

    func setup() {
        guard !didSetup else { return }
        didSetup = true

        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        }

        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.clearCompletedBadge()
            }
        }
    }

    func clearCompletedBadge() {
        guard unseenCompletedCount > 0 || NSApp.dockTile.badgeLabel != nil else { return }
        unseenCompletedCount = 0
        NSApp.dockTile.badgeLabel = nil
        NSApp.dockTile.display()
    }

    func updateDockProgress(activeDownloads: [(completed: Int64, total: Int64)], hasStarting: Bool) {
        if activeDownloads.isEmpty && !hasStarting {
            if lastDisplayedProgress != nil {
                lastDisplayedProgress = nil
                NSApp.dockTile.contentView = nil
                NSApp.dockTile.display()
            }
            return
        }

        let totalBytes = activeDownloads.reduce(Int64(0)) { $0 + max(0, $1.total) }
        let completedBytes = activeDownloads.reduce(Int64(0)) { $0 + max(0, $1.completed) }
        let fraction: Double
        if totalBytes > 0 {
            fraction = min(max(Double(completedBytes) / Double(totalBytes), 0.02), 1.0)
        } else {
            fraction = 0.04
        }

        if let last = lastDisplayedProgress, abs(last - fraction) < 0.005 {
            return
        }
        lastDisplayedProgress = fraction

        if NSApp.dockTile.contentView !== dockProgressView {
            NSApp.dockTile.contentView = dockProgressView
        }
        dockProgressView.progress = fraction
        dockProgressView.needsDisplay = true
        NSApp.dockTile.display()
    }

    func notifyDownloadCompleted(fileName: String, sizeText: String) {
        if NSApp.isActive {
            NSSound(named: "Glass")?.play()
            return
        }

        unseenCompletedCount += 1
        NSApp.dockTile.badgeLabel = "\(unseenCompletedCount)"
        NSApp.dockTile.display()
        NSApp.requestUserAttention(.informationalRequest)

        guard Bundle.main.bundleIdentifier != nil else {
            NSSound(named: "Glass")?.play()
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "Download Complete"
        content.body = (sizeText.isEmpty || sizeText == "—") ? fileName : "\(fileName) • \(sizeText)"
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "download-complete-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}

private final class DockTileProgressView: NSView {
    var progress: Double = 0

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        if let icon = NSApp.applicationIconImage {
            icon.draw(in: bounds)
        }

        let margin: CGFloat = 12
        let barHeight: CGFloat = 12
        let trackRect = NSRect(
            x: margin,
            y: 10,
            width: bounds.width - (margin * 2),
            height: barHeight
        )

        let trackPath = NSBezierPath(roundedRect: trackRect, xRadius: barHeight / 2, yRadius: barHeight / 2)
        NSColor.black.withAlphaComponent(0.68).setFill()
        trackPath.fill()

        NSColor.white.withAlphaComponent(0.32).setStroke()
        trackPath.lineWidth = 1.0
        trackPath.stroke()

        let inset: CGFloat = 2.0
        let maxFillWidth = max(0, trackRect.width - (inset * 2))
        let fillHeight = trackRect.height - (inset * 2)
        let clamped = min(max(progress, 0.04), 1.0)
        let fillWidth = max(fillHeight, maxFillWidth * CGFloat(clamped))

        let fillRect = NSRect(
            x: trackRect.minX + inset,
            y: trackRect.minY + inset,
            width: min(fillWidth, maxFillWidth),
            height: fillHeight
        )
        let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: fillHeight / 2, yRadius: fillHeight / 2)
        NSColor.white.withAlphaComponent(0.95).setFill()
        fillPath.fill()
    }
}
