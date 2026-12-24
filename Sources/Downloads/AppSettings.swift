import Foundation
import SwiftUI

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @AppStorage("maxConcurrentDownloads") var maxConcurrentDownloads: Int = 5 {
        didSet {
            Task { await Aria2DownloadManager.shared.applyGlobalOptions(maxConcurrent: maxConcurrentDownloads, speedLimitMBs: speedLimitMBs) }
        }
    }

    @AppStorage("speedLimitMBs") var speedLimitMBs: Int = 0 {
        didSet {
            Task { await Aria2DownloadManager.shared.applyGlobalOptions(maxConcurrent: maxConcurrentDownloads, speedLimitMBs: speedLimitMBs) }
        }
    }

    @AppStorage("autoExtractArchives") var autoExtractArchives: Bool = true
    @AppStorage("autoExtractViaArchiveApp") var autoExtractViaArchiveApp: Bool = true
    @AppStorage("trashArchivesAfterExtract") var trashArchivesAfterExtract: Bool = false
    @AppStorage("archivePassword") var archivePassword: String = ""
    @AppStorage("verifyChecksums") var verifyChecksums: Bool = true

    @AppStorage("enableClickNLoad") var enableClickNLoad: Bool = true {
        didSet {
            if enableClickNLoad {
                ClickNLoadServer.shared.start()
            } else {
                ClickNLoadServer.shared.stop()
            }
        }
    }

    private init() {}
}

struct SettingsView: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section("Queue & Bandwidth") {
                Stepper(
                    "Max concurrent downloads: \(settings.maxConcurrentDownloads)",
                    value: $settings.maxConcurrentDownloads,
                    in: 1...10
                )

                Picker("Global speed limit", selection: $settings.speedLimitMBs) {
                    Text("Unlimited").tag(0)
                    Text("5 MB/s").tag(5)
                    Text("10 MB/s").tag(10)
                    Text("25 MB/s").tag(25)
                    Text("50 MB/s").tag(50)
                    Text("100 MB/s").tag(100)
                }
            }

            Section("Post-Download & Archive Handoff") {
                Toggle("Verify MD5 / SHA-256 checksums automatically", isOn: $settings.verifyChecksums)
                Toggle("Auto-extract completed archives", isOn: $settings.autoExtractArchives)

                if settings.autoExtractArchives {
                    Toggle("Hand off to Archive.app", isOn: $settings.autoExtractViaArchiveApp)
                    Text("Opens completed archives in Archive.app, or Archive Utility.app for unsupported compression formats.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !settings.autoExtractViaArchiveApp {
                        Toggle("Move archive parts to Trash after extraction", isOn: $settings.trashArchivesAfterExtract)
                        SecureField("Default archive password (optional)", text: $settings.archivePassword)
                    }
                }
            }

            Section("Browser Integration") {
                Toggle("Enable Click'n'Load listener (127.0.0.1:9666)", isOn: $settings.enableClickNLoad)
                Text("Allows browser Click'n'Load buttons to send encrypted link batches directly to Downloads.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
