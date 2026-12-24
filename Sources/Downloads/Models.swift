import AppKit
import DownloadsCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum ResumabilityCapability: Equatable, Codable {
    case unknown
    case resumable(maxThreads: Int)
    case singleStreamOnly(reason: String)

    var isResumable: Bool {
        if case .resumable = self { return true }
        return false
    }

    var badgeTitle: String {
        switch self {
        case .unknown:
            return "Checking…"
        case .resumable(let threads):
            return "Resumable (\(threads)×)"
        case .singleStreamOnly:
            return "1× Stream Only"
        }
    }

    var shortLabel: String {
        switch self {
        case .unknown:
            return "Checking…"
        case .resumable(let threads):
            return "\(threads)× Resumable"
        case .singleStreamOnly:
            return "1× Stream"
        }
    }

    var detailedDescription: String {
        switch self {
        case .unknown:
            return "Range support not yet verified"
        case .resumable(let threads):
            return "Supports HTTP Byte-Ranges (Accept-Ranges: bytes) and \(threads)-thread aria2c acceleration with pause/resume."
        case .singleStreamOnly(let reason):
            return reason
        }
    }

    var badgeColor: Color {
        switch self {
        case .unknown: return .secondary
        case .resumable: return .green
        case .singleStreamOnly: return .orange
        }
    }

    var symbolName: String {
        switch self {
        case .unknown: return "questionmark.circle"
        case .resumable: return "arrow.clockwise.circle.fill"
        case .singleStreamOnly: return "exclamationmark.circle.fill"
        }
    }
}

enum DownloadState: Equatable, Codable {
    case idle
    case starting
    case downloading(gid: String, completedBytes: Int64, totalBytes: Int64, speedBytesPerSec: Int64, connections: Int)
    case paused(gid: String, completedBytes: Int64, totalBytes: Int64)
    case completed(localPath: String)
    case failed(gid: String?, error: String)

    var isActive: Bool {
        switch self {
        case .starting, .downloading: return true
        default: return false
        }
    }

    var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }

    var isCompleted: Bool {
        if case .completed = self { return true }
        return false
    }

    var layoutPhase: Int {
        switch self {
        case .idle, .starting: return 0
        case .downloading, .paused: return 1
        case .completed, .failed: return 2
        }
    }

    var gid: String? {
        switch self {
        case .downloading(let gid, _, _, _, _): return gid
        case .paused(let gid, _, _): return gid
        case .failed(let gid, _): return gid
        default: return nil
        }
    }
}

enum SidebarFilter: Hashable, Identifiable {
    case all
    case resolved
    case downloading
    case completed
    case resolving
    case failed
    case host(SupportedHost)

    var id: String {
        switch self {
        case .all: return "all"
        case .resolved: return "resolved"
        case .downloading: return "downloading"
        case .completed: return "completed"
        case .resolving: return "resolving"
        case .failed: return "failed"
        case .host(let h): return "host-\(h.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .all: return "All Links"
        case .resolved: return "Ready Links"
        case .downloading: return "Downloading"
        case .completed: return "Downloaded"
        case .resolving: return "Resolving"
        case .failed: return "Failed"
        case .host(let h): return h.rawValue
        }
    }

    var symbol: String {
        switch self {
        case .all: return "tray.full.fill"
        case .resolved: return "link.circle.fill"
        case .downloading: return "arrow.down.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .resolving: return "arrow.triangle.2.circlepath.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .host(let h): return h.symbolName
        }
    }
}

struct ArchiveEntry: Identifiable, Hashable, Codable {
    var id = UUID()
    let name: String
    let sizeBytes: Int64
    let directURL: String

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    var shortName: String {
        (name as NSString).lastPathComponent
    }
}

enum ResolutionStatus: Equatable, Codable {
    case queued
    case resolving(step: String)
    case resolved
    case failed(error: String)

    var isResolving: Bool {
        if case .resolving = self { return true }
        return false
    }

    var isResolved: Bool {
        if case .resolved = self { return true }
        return false
    }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

struct ResolvedFileItem: Identifiable, Equatable, Codable {
    let id: UUID
    let sourceURL: String
    let host: SupportedHost
    var fileName: String
    var sizeText: String
    var sizeBytes: Int64?
    var directURL: String
    var alternateURL: String?
    var cookieToken: String?
    var cookieHeader: String?
    var customHeaders: [String: String]?
    var md5Hash: String?
    var refererURL: String?
    var megaKey: String?
    var checksumStatus: ChecksumStatus?
    var resumability: ResumabilityCapability
    var archiveEntries: [ArchiveEntry]
    var status: ResolutionStatus
    var downloadState: DownloadState
    let addedAt: Date

    init(
        id: UUID = UUID(),
        sourceURL: String,
        host: SupportedHost,
        fileName: String? = nil,
        sizeText: String = "—",
        sizeBytes: Int64? = nil,
        directURL: String = "",
        alternateURL: String? = nil,
        cookieToken: String? = nil,
        cookieHeader: String? = nil,
        customHeaders: [String: String]? = nil,
        md5Hash: String? = nil,
        refererURL: String? = nil,
        megaKey: String? = nil,
        checksumStatus: ChecksumStatus? = nil,
        resumability: ResumabilityCapability = .unknown,
        archiveEntries: [ArchiveEntry] = [],
        status: ResolutionStatus = .queued,
        downloadState: DownloadState = .idle,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.host = host
        self.fileName = fileName ?? Self.inferFilename(from: sourceURL)
        self.sizeText = sizeText
        self.sizeBytes = sizeBytes
        self.directURL = directURL
        self.alternateURL = alternateURL
        self.cookieToken = cookieToken
        self.cookieHeader = cookieHeader
        self.customHeaders = customHeaders
        self.md5Hash = md5Hash
        self.refererURL = refererURL
        self.megaKey = megaKey
        self.checksumStatus = checksumStatus
        self.resumability = resumability
        self.archiveEntries = archiveEntries
        self.status = status
        self.downloadState = downloadState
        self.addedAt = addedAt
    }

    static func inferFilename(from urlString: String) -> String {
        guard let url = URL(string: urlString) else { return urlString }
        if let frag = url.fragment?.removingPercentEncoding,
           !frag.isEmpty,
           !frag.hasPrefix("!"),
           !frag.hasPrefix("F!"),
           frag.contains(".") {
            return frag
        }
        let last = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        if !last.isEmpty && last != "/" && !last.starts(with: "?") {
            return last
        }
        if let q = url.query, !q.isEmpty {
            return "\(url.host ?? "Link") (\(q.prefix(16)))"
        }
        return urlString
    }

    var finderIcon: NSImage {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if !ext.isEmpty, let utType = UTType(filenameExtension: ext) {
            return NSWorkspace.shared.icon(for: utType)
        }
        return NSWorkspace.shared.icon(for: .data)
    }

    var fileKindDescription: String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if !ext.isEmpty, let utType = UTType(filenameExtension: ext),
           let desc = utType.localizedDescription, !desc.isEmpty {
            return desc
        }
        if !ext.isEmpty {
            return "\(ext.uppercased()) File"
        }
        return "Document"
    }

    var effectiveThreads: Int {
        switch resumability {
        case .resumable(let maxThreads):
            return maxThreads
        case .singleStreamOnly:
            return 1
        case .unknown:
            return host.recommendedThreads
        }
    }

    var curlCommand: String {
        guard !directURL.isEmpty else { return "" }
        var parts = ["curl -L -C -"]
        if !fileName.isEmpty && fileName.contains(".") {
            let safeName = fileName.replacingOccurrences(of: "\"", with: "\\\"")
            parts.append("-o \"\(safeName)\"")
        } else {
            parts.append("-O")
        }
        if let token = cookieToken, !token.isEmpty {
            parts.append("-b \"accountToken=\(token)\"")
        } else if let cookie = cookieHeader, !cookie.isEmpty {
            let safeCookie = cookie.replacingOccurrences(of: "\"", with: "\\\"")
            parts.append("-b \"\(safeCookie)\"")
        }
        if let ref = refererURL, !ref.isEmpty {
            parts.append("-e \"\(ref)\"")
        }
        parts.append("\"\(directURL)\"")
        return parts.joined(separator: " \\\n  ")
    }

    var aria2Command: String {
        guard !directURL.isEmpty else { return "" }
        let connections = effectiveThreads
        var parts = ["aria2c --async-dns=false --file-allocation=none -x \(connections) -s \(connections) -c"]
        if let token = cookieToken, !token.isEmpty {
            parts.append("--header=\"Cookie: accountToken=\(token)\"")
        } else if let cookie = cookieHeader, !cookie.isEmpty {
            let safeCookie = cookie.replacingOccurrences(of: "\"", with: "\\\"")
            parts.append("--header=\"Cookie: \(safeCookie)\"")
        }
        if let ref = refererURL, !ref.isEmpty {
            parts.append("--referer=\"\(ref)\"")
        }
        if !fileName.isEmpty && fileName.contains(".") {
            let safeName = fileName.replacingOccurrences(of: "\"", with: "\\\"")
            parts.append("-o \"\(safeName)\"")
        }
        parts.append("\"\(directURL)\"")
        return parts.joined(separator: " \\\n  ")
    }
}
