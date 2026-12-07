import AppKit
import SwiftUI

extension Notification.Name {
    static let openDLCFiles = Notification.Name("DownloadsOpenDLCFiles")
    static let openDLCPanel = Notification.Name("DownloadsOpenDLCPanel")
    static let pasteAndResolve = Notification.Name("DownloadsPasteAndResolve")
    static let removeSelected = Notification.Name("DownloadsRemoveSelected")
    static let focusLinkField = Notification.Name("DownloadsFocusLinkField")
    static let downloadSelected = Notification.Name("DownloadsDownloadSelected")
    static let downloadAllReady = Notification.Name("DownloadsDownloadAllReady")
    static let togglePauseSelected = Notification.Name("DownloadsTogglePauseSelected")
    static let refreshSelected = Notification.Name("DownloadsRefreshSelected")
    static let copyDirectLinks = Notification.Name("DownloadsCopyDirectLinks")
    static let toggleInspector = Notification.Name("DownloadsToggleInspector")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var pendingDLCURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        DockAndNotificationManager.shared.setup()
        if AppSettings.shared.enableClickNLoad {
            ClickNLoadServer.shared.start()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let dlcURLs = urls.filter { $0.pathExtension.lowercased() == "dlc" }
        guard !dlcURLs.isEmpty else { return }
        Self.pendingDLCURLs.append(contentsOf: dlcURLs)
        NotificationCenter.default.post(name: .openDLCFiles, object: dlcURLs)
    }

    func applicationWillTerminate(_ notification: Notification) {
        ClickNLoadServer.shared.stop()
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
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    UpdateChecker.check(
                        repo: "passs0/Downloads",
                        appName: "Downloads",
                        fallbackURL: URL(string: "https://github.com/passs0/Downloads/releases")
                    )
                }
            }

            CommandGroup(replacing: .importExport) {
                Button("Open .dlc File…") {
                    NotificationCenter.default.post(name: .openDLCPanel, object: nil)
                }
                .keyboardShortcut("o", modifiers: [.command])
            }

            CommandGroup(after: .pasteboard) {
                Button("Paste & Resolve Links") {
                    NotificationCenter.default.post(name: .pasteAndResolve, object: nil)
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])

                Divider()

                Button("Remove Selected") {
                    NotificationCenter.default.post(name: .removeSelected, object: nil)
                }
                .keyboardShortcut(.delete, modifiers: [.command])
            }

            CommandMenu("Links") {
                Button("Focus Link Field") {
                    NotificationCenter.default.post(name: .focusLinkField, object: nil)
                }
                .keyboardShortcut("l", modifiers: [.command])

                Divider()

                Button("Download Selected") {
                    NotificationCenter.default.post(name: .downloadSelected, object: nil)
                }
                .keyboardShortcut("d", modifiers: [.command])

                Button("Download All Ready") {
                    NotificationCenter.default.post(name: .downloadAllReady, object: nil)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button("Pause / Resume Selected") {
                    NotificationCenter.default.post(name: .togglePauseSelected, object: nil)
                }
                .keyboardShortcut(".", modifiers: [.command])

                Button("Refresh Selected Link") {
                    NotificationCenter.default.post(name: .refreshSelected, object: nil)
                }
                .keyboardShortcut("r", modifiers: [.command])

                Divider()

                Button("Copy Direct Link(s)") {
                    NotificationCenter.default.post(name: .copyDirectLinks, object: nil)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            }

            CommandGroup(after: .sidebar) {
                Button("Toggle Inspector") {
                    NotificationCenter.default.post(name: .toggleInspector, object: nil)
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
            }
        }

        Settings {
            SettingsView()
        }
    }
}
