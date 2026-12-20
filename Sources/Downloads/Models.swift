import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum SupportedHost: String, CaseIterable, Identifiable, Codable {
    case gofile = "Gofile"
    case vikingfile = "VikingFile"
    case pixeldrain = "Pixeldrain"
    case buzzheavier = "Buzzheavier"
    case fuckingfast = "FuckingFast"
    case datanodes = "DataNodes"
    case dropdrive = "DropDrive"
    case rootz = "Rootz"
    case sendcm = "Send.cm"
    case akirabox = "AkiraBox"
    case krakenfiles = "KrakenFiles"
    case qiwi = "Qiwi"
    case megadb = "MegaDB"
    case mediafire = "MediaFire"
    case fichier = "1fichier"
    case fileditch = "FileDitch"
    case workupload = "Workupload"
    case internetArchive = "Internet Archive"
    case catbox = "Catbox"
    case dropbox = "Dropbox"
    case github = "GitHub"
    case huggingface = "Hugging Face"
    case filesyard = "FilesYard"
    case filekeeper = "FileKeeper"
    case mocha = "Mocha"
    case mega = "MEGA"
    case uploadhaven = "UploadHaven"
    case unknown = "Unknown"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .gofile: return "cloud.fill"
        case .vikingfile: return "bolt.horizontal.circle.fill"
        case .pixeldrain: return "drop.circle.fill"
        case .buzzheavier: return "flame.circle.fill"
        case .fuckingfast: return "hare.fill"
        case .datanodes: return "server.rack"
        case .dropdrive: return "externaldrive.fill.badge.icloud"
        case .rootz: return "cube.box.fill"
        case .sendcm: return "paperplane.circle.fill"
        case .akirabox: return "shippingbox.circle.fill"
        case .krakenfiles: return "waveform.circle.fill"
        case .qiwi: return "bird.fill"
        case .megadb: return "cylinder.split.1x2.fill"
        case .mediafire: return "flame.fill"
        case .fichier: return "externaldrive.fill.badge.checkmark"
        case .fileditch: return "archivebox.fill"
        case .workupload: return "arrow.up.doc.fill"
        case .internetArchive: return "building.columns.fill"
        case .catbox: return "cat.fill"
        case .dropbox: return "shippingbox.fill"
        case .github: return "chevron.left.forwardslash.chevron.right"
        case .huggingface: return "cpu.fill"
        case .filesyard: return "tray.2.fill"
        case .filekeeper: return "lock.doc.fill"
        case .mocha: return "cup.and.saucer.fill"
        case .mega: return "m.circle.fill"
        case .uploadhaven: return "arrow.down.doc.fill"
        case .unknown: return "questionmark.circle"
        }
    }

    var accentColor: Color {
        switch self {
        case .gofile: return .blue
        case .vikingfile: return .orange
        case .pixeldrain: return .cyan
        case .buzzheavier: return .yellow
        case .fuckingfast: return .pink
        case .datanodes: return .teal
        case .dropdrive: return .green
        case .rootz: return .indigo
        case .sendcm: return .blue
        case .akirabox: return .red
        case .krakenfiles: return .purple
        case .qiwi: return .green
        case .megadb: return .orange
        case .mediafire: return .mint
        case .fichier: return .purple
        case .fileditch: return .indigo
        case .workupload: return .purple
        case .internetArchive: return .teal
        case .catbox: return .orange
        case .dropbox: return .blue
        case .github: return .primary
        case .huggingface: return .yellow
        case .filesyard: return .green
        case .filekeeper: return .blue
        case .mocha: return .brown
        case .mega: return .red
        case .uploadhaven: return .green
        case .unknown: return .secondary
        }
    }

    var recommendedThreads: Int {
        switch self {
        case .gofile: return 8
        case .vikingfile: return 8
        case .pixeldrain: return 8
        case .buzzheavier: return 8
        case .fuckingfast: return 8
        case .datanodes: return 8
        case .dropdrive: return 8
        case .rootz: return 8
        case .sendcm: return 8
        case .akirabox: return 8
        case .krakenfiles: return 8
        case .qiwi: return 8
        case .megadb: return 4
        case .mediafire: return 8
        case .fileditch: return 4
        case .fichier: return 1
        case .workupload: return 8
        case .internetArchive: return 16
        case .catbox: return 8
        case .dropbox: return 8
        case .github: return 8
        case .huggingface: return 16
        case .filesyard: return 8
        case .filekeeper: return 4
        case .mocha: return 8
        case .mega: return 1
        case .uploadhaven: return 4
        case .unknown: return 4
        }
    }

    var badgeNote: String {
        switch self {
        case .gofile: return "Requires Cookie Header for CLI"
        case .vikingfile: return "Static Direct CDN Link"
        case .pixeldrain: return "Direct REST API Stream"
        case .buzzheavier: return "Signed HTMX Direct CDN Link"
        case .fuckingfast: return "Direct dl.fuckingfast.co CDN Link"
        case .datanodes: return "Direct node*.datanodes.to:8443 Link"
        case .dropdrive: return "24-Hour Signed Direct CDN Link"
        case .rootz: return "Direct Alcyone R2 CDN Link"
        case .sendcm: return "Direct datatransfer.to CDN Link"
        case .akirabox: return "Signed AkiraBox Storage Link"
        case .krakenfiles: return "Direct krakencloud.net CDN Link"
        case .qiwi: return "Direct spyderrock.com CDN Link"
        case .megadb: return "Signed MegaDB Direct Link"
        case .mediafire: return "Direct download*.mediafire.com Link"
        case .fichier: return "Single-Connection Token"
        case .fileditch: return "Signed Direct Storage Link"
        case .workupload: return "Direct s*.workupload.com Link"
        case .internetArchive: return "Direct 16× Segmented CDN Link"
        case .catbox: return "Direct Catbox CDN Link"
        case .dropbox: return "Direct dl.dropboxusercontent.com Link"
        case .github: return "Direct GitHub Release / Raw CDN"
        case .huggingface: return "Direct 16× Segmented HF CDN Link"
        case .filesyard: return "Signed dl.filesyard.com CDN Link"
        case .filekeeper: return "Direct FileKeeper XFS Link"
        case .mocha: return "Signed Mocha Turnstile Ticket Link"
        case .mega: return "AES-128-CTR Encrypted Stream (Decrypted Natively)"
        case .uploadhaven: return "Direct UploadHaven CDN Link"
        case .unknown: return "Unsupported Host"
        }
    }

    static func detect(from urlString: String) -> SupportedHost {
        let lower = urlString.lowercased()
        if lower.contains("mega.nz/") || lower.contains("mega.co.nz/") {
            return .mega
        } else if lower.contains("uploadhaven.com/") {
            return .uploadhaven
        } else if lower.contains("gofile.io/") {
            return .gofile
        } else if lower.contains("vikingfile.com/") || lower.contains("vik1ngfile.site/") || lower.contains("vik1ngf1le.online/") || lower.contains("vik1ngf1le.site/") {
            return .vikingfile
        } else if lower.contains("pixeldrain.com/") || lower.contains("pixeldrain.net/") {
            return .pixeldrain
        } else if lower.contains("buzzheavier.com/") || lower.contains("bzzhr.co/") || lower.contains("buzzheavier.org/") {
            return .buzzheavier
        } else if lower.contains("fuckingfast.co/") || lower.contains("fuckingfast.net/") {
            return .fuckingfast
        } else if lower.contains("datanodes.to/") {
            return .datanodes
        } else if lower.contains("dropdrive.rip/") || lower.contains("dropdrive.org/") || lower.contains("dropdrive.com/") {
            return .dropdrive
        } else if lower.contains("rootz.so/") {
            return .rootz
        } else if lower.contains("send.cm/") || lower.contains("send.now/") {
            return .sendcm
        } else if lower.contains("akirabox.to/") || lower.contains("akirabox.com/") {
            return .akirabox
        } else if lower.contains("krakenfiles.com/") {
            return .krakenfiles
        } else if lower.contains("qiwi.gg/") || lower.contains("spyderrock.com/") {
            return .qiwi
        } else if lower.contains("megadb.net/") {
            return .megadb
        } else if lower.contains("mediafire.com/") {
            return .mediafire
        } else if lower.contains("1fichier.com/") {
            return .fichier
        } else if lower.contains("fileditch") || lower.contains("theditch.st/") {
            return .fileditch
        } else if lower.contains("workupload.com/") {
            return .workupload
        } else if lower.contains("archive.org/") {
            return .internetArchive
        } else if lower.contains("catbox.moe/") {
            return .catbox
        } else if lower.contains("dropbox.com/") || lower.contains("dropboxusercontent.com/") {
            return .dropbox
        } else if lower.contains("github.com/") || lower.contains("githubusercontent.com/") {
            return .github
        } else if lower.contains("huggingface.co/") || lower.contains("hf.co/") {
            return .huggingface
        } else if lower.contains("filesyard.com/") {
            return .filesyard
        } else if lower.contains("filekeeper.net/") {
            return .filekeeper
        } else if lower.contains("mocha.my/") {
            return .mocha
        }
        return .unknown
    }
}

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
