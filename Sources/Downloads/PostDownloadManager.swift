import AppKit
import CryptoKit
import Foundation

enum ChecksumStatus: Equatable, Codable {
    case verifying
    case verified(String)
    case mismatch(expected: String, actual: String)
}

actor PostDownloadManager {
    static let shared = PostDownloadManager()

    private var extractedKeys: Set<String> = []

    func verifyChecksum(filePath: String, expected: String) async -> ChecksumStatus {
        let cleanExpected = expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanExpected.isEmpty,
              FileManager.default.fileExists(atPath: filePath) else {
            return .mismatch(expected: expected, actual: "missing")
        }

        return await Task.detached(priority: .utility) {
            guard let handle = FileHandle(forReadingAtPath: filePath) else {
                return ChecksumStatus.mismatch(expected: cleanExpected, actual: "unreadable")
            }
            defer { try? handle.close() }

            let chunkSize = 1_048_576 // 1 MB
            if cleanExpected.count == 64 {
                var hasher = SHA256()
                while true {
                    let data = handle.readData(ofLength: chunkSize)
                    if data.isEmpty { break }
                    hasher.update(data: data)
                }
                let actual = hasher.finalize().map { String(format: "%02x", $0) }.joined()
                return actual == cleanExpected
                    ? .verified(actual)
                    : .mismatch(expected: cleanExpected, actual: actual)
            } else {
                var hasher = Insecure.MD5()
                while true {
                    let data = handle.readData(ofLength: chunkSize)
                    if data.isEmpty { break }
                    hasher.update(data: data)
                }
                let actual = hasher.finalize().map { String(format: "%02x", $0) }.joined()
                return actual == cleanExpected
                    ? .verified(actual)
                    : .mismatch(expected: cleanExpected, actual: actual)
            }
        }.value
    }

    struct ExtractionOutcome: Sendable {
        let message: String
        let extractedTo: String?
    }

    private static let archiveAppURL = URL(fileURLWithPath: "/Applications/Archive.app")
    private static let archiveUtilityURL = URL(fileURLWithPath: "/System/Library/CoreServices/Applications/Archive Utility.app")

    private static let archiveAppSupportedExtensions: Set<String> = [
        "zip", "tar", "gz", "tgz", "bz2", "tbz2", "tbz", "xz", "txz",
        "7z", "rar", "zst", "tzst", "lzma", "lha", "lzh", "arj", "cab",
        "cpio", "cpgz", "z01", "001", "r00", "iso", "xar", "pkg", "exe",
        "msi", "wim", "esd", "chm", "squashfs", "vhd", "vhdx", "vmdk",
        "qcow2", "rpm", "deb"
    ]

    private static let extraCompressionExtensions: Set<String> = [
        "sit", "sitx", "hqx", "bin", "cpt", "ace", "aar", "yaa",
        "z", "bz", "taz", "lz", "lzo", "rz", "arc", "zoo", "uue"
    ]

    func extractIfReady(
        completedItem: ResolvedFileItem,
        localPath: String,
        allItems: [ResolvedFileItem],
        password: String,
        trashAfterExtract: Bool,
        handoffToArchiveApp: Bool = true
    ) async -> ExtractionOutcome? {
        let url = URL(fileURLWithPath: localPath)
        let name = url.lastPathComponent
        let lower = name.lowercased()
        let ext = url.pathExtension.lowercased()

        // Determine archive family & whether this is a multi-part archive
        let partPrefix = Self.multiPartPrefix(for: lower)
        let isArchiveAppSupported = partPrefix != nil || Self.archiveAppSupportedExtensions.contains(ext)
        let isExtraCompression = Self.extraCompressionExtensions.contains(ext)
        let isSingleCLIArchive = lower.hasSuffix(".zip")
            || lower.hasSuffix(".tar")
            || lower.hasSuffix(".tar.gz")
            || lower.hasSuffix(".tgz")
            || lower.hasSuffix(".tar.bz2")
            || lower.hasSuffix(".tar.xz")
            || (lower.hasSuffix(".rar") && partPrefix == nil)
            || (lower.hasSuffix(".7z") && partPrefix == nil)

        if handoffToArchiveApp {
            guard isArchiveAppSupported || isExtraCompression else { return nil }
        } else {
            guard partPrefix != nil || isSingleCLIArchive else { return nil }
        }

        var archivePartsToExtract: [URL] = [url]
        var primaryArchiveURL = url
        let extractionKey: String

        if let prefix = partPrefix {
            // Find all items in the list belonging to the same multi-part set
            let siblingItems = allItems.filter { item in
                Self.multiPartPrefix(for: item.fileName.lowercased()) == prefix
            }
            // Wait until every sibling part has finished downloading
            guard !siblingItems.isEmpty,
                  siblingItems.allSatisfy({ $0.downloadState.isCompleted }) else {
                return nil
            }
            let partURLs = siblingItems.compactMap { item -> URL? in
                if case .completed(let p) = item.downloadState {
                    return URL(fileURLWithPath: p)
                }
                return nil
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

            guard let firstPart = partURLs.first,
                  FileManager.default.fileExists(atPath: firstPart.path) else {
                return nil
            }
            primaryArchiveURL = firstPart
            archivePartsToExtract = partURLs
            extractionKey = url.deletingLastPathComponent().appendingPathComponent(prefix).path
        } else {
            extractionKey = localPath
        }

        guard !extractedKeys.contains(extractionKey) else { return nil }
        extractedKeys.insert(extractionKey)

        if handoffToArchiveApp {
            let hasArchiveApp = FileManager.default.fileExists(atPath: Self.archiveAppURL.path)
            let targetAppURL: URL
            let appLabel: String
            if hasArchiveApp && isArchiveAppSupported {
                targetAppURL = Self.archiveAppURL
                appLabel = "Archive.app"
            } else if FileManager.default.fileExists(atPath: Self.archiveUtilityURL.path) {
                targetAppURL = Self.archiveUtilityURL
                appLabel = "Archive Utility.app"
            } else {
                extractedKeys.remove(extractionKey)
                return ExtractionOutcome(
                    message: "Neither Archive.app nor Archive Utility.app was found.",
                    extractedTo: nil
                )
            }

            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            do {
                try await NSWorkspace.shared.open([primaryArchiveURL], withApplicationAt: targetAppURL, configuration: config)
                return ExtractionOutcome(
                    message: "Handed off \(primaryArchiveURL.lastPathComponent) to \(appLabel)",
                    extractedTo: primaryArchiveURL.deletingLastPathComponent().path
                )
            } catch {
                extractedKeys.remove(extractionKey)
                return ExtractionOutcome(
                    message: "Failed to hand off to \(appLabel): \(error.localizedDescription)",
                    extractedTo: nil
                )
            }
        }

        let destDir = primaryArchiveURL.deletingLastPathComponent()
        let ok: Bool
        let toolError: String?

        let primaryLower = primaryArchiveURL.lastPathComponent.lowercased()
        if primaryLower.hasSuffix(".zip") && password.isEmpty {
            (ok, toolError) = await runProcess("/usr/bin/ditto", args: ["-x", "-k", primaryArchiveURL.path, destDir.path])
        } else if primaryLower.hasSuffix(".tar") || primaryLower.hasSuffix(".tar.gz") || primaryLower.hasSuffix(".tgz")
                    || primaryLower.hasSuffix(".tar.bz2") || primaryLower.hasSuffix(".tar.xz") {
            (ok, toolError) = await runProcess("/usr/bin/tar", args: ["-xf", primaryArchiveURL.path, "-C", destDir.path])
        } else if let unar = Self.findExecutable(["/opt/homebrew/bin/unar", "/usr/local/bin/unar"]) {
            var args = ["-f", "-o", destDir.path]
            if !password.isEmpty { args += ["-p", password] }
            args.append(primaryArchiveURL.path)
            (ok, toolError) = await runProcess(unar, args: args)
        } else if let sevenZip = Self.findExecutable(["/opt/homebrew/bin/7zz", "/opt/homebrew/bin/7z", "/usr/local/bin/7zz", "/usr/local/bin/7z"]) {
            var args = ["x", "-y", "-o\(destDir.path)"]
            if !password.isEmpty { args.append("-p\(password)") }
            args.append(primaryArchiveURL.path)
            (ok, toolError) = await runProcess(sevenZip, args: args)
        } else {
            extractedKeys.remove(extractionKey)
            return ExtractionOutcome(
                message: "Install unar (`brew install unar`) to auto-extract .rar/.7z archives",
                extractedTo: nil
            )
        }

        if ok {
            if trashAfterExtract {
                for part in archivePartsToExtract {
                    try? FileManager.default.trashItem(at: part, resultingItemURL: nil)
                }
            }
            return ExtractionOutcome(
                message: "Extracted \(primaryArchiveURL.lastPathComponent)",
                extractedTo: destDir.path
            )
        } else {
            extractedKeys.remove(extractionKey)
            return ExtractionOutcome(
                message: "Extraction failed: \(toolError ?? "unknown error")",
                extractedTo: nil
            )
        }
    }

    private static let multiPartRegexes: [NSRegularExpression] = [
        #"^(.+?)\.part\d+\.rar$"#,
        #"^(.+?)\.7z\.\d{3}$"#,
        #"^(.+?)\.zip\.\d{3}$"#,
        #"^(.+?)\.r\d{2}$"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    private static func multiPartPrefix(for lowerFileName: String) -> String? {
        let range = NSRange(lowerFileName.startIndex..<lowerFileName.endIndex, in: lowerFileName)
        for regex in multiPartRegexes {
            if let match = regex.firstMatch(in: lowerFileName, range: range),
               match.numberOfRanges > 1,
               let r = Range(match.range(at: 1), in: lowerFileName) {
                return String(lowerFileName[r])
            }
        }
        return nil
    }

    private static func findExecutable(_ paths: [String]) -> String? {
        paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func runProcess(_ path: String, args: [String]) async -> (Bool, String?) {
        await Task.detached(priority: .utility) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: path)
            proc.arguments = args
            let errPipe = Pipe()
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = errPipe
            do {
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus == 0 {
                    return (true, nil)
                }
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                return (false, errStr?.isEmpty == false ? errStr : "exit \(proc.terminationStatus)")
            } catch {
                return (false, error.localizedDescription)
            }
        }.value
    }
}
