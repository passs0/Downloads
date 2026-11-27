import AppKit
import SwiftUI

extension Notification.Name {
    static let openDLCFiles = Notification.Name("DownloadsOpenDLCFiles")
    static let openDLCPanel = Notification.Name("DownloadsOpenDLCPanel")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var pendingDLCURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let dlcURLs = urls.filter { $0.pathExtension.lowercased() == "dlc" }
        guard !dlcURLs.isEmpty else { return }
        Self.pendingDLCURLs.append(contentsOf: dlcURLs)
        NotificationCenter.default.post(name: .openDLCFiles, object: dlcURLs)
    }

    func applicationWillTerminate(_ notification: Notification) {
        Aria2DownloadManager.shared.shutdownDaemonSync()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct DownloadsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Downloads") {
            ContentView()
                .onOpenURL { url in
                    if url.pathExtension.lowercased() == "dlc" {
                        AppDelegate.pendingDLCURLs.append(url)
                        NotificationCenter.default.post(name: .openDLCFiles, object: [url])
                    }
                }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: true))
        .defaultSize(width: 1140, height: 700)
        .commands {
            CommandGroup(replacing: .importExport) {
                Button("Open .dlc File…") {
                    NotificationCenter.default.post(name: .openDLCPanel, object: nil)
                }
                .keyboardShortcut("o", modifiers: [.command])
            }
        }
    }
}
