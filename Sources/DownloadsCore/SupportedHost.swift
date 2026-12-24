import Foundation
import SwiftUI

public enum SupportedHost: String, CaseIterable, Identifiable, Codable, Sendable {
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
    case pillowcase = "Pillowcase"
    case mixdrop = "Mixdrop"
    case streamable = "Streamable"
    case doodstream = "DoodStream"
    case unknown = "Unknown"

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = SupportedHost(rawValue: raw) ?? .unknown
    }

    public var id: String { rawValue }

    public var symbolName: String {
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
        case .pillowcase: return "headphones.circle.fill"
        case .mixdrop: return "play.rectangle.fill"
        case .streamable: return "video.circle.fill"
        case .doodstream: return "film.circle.fill"
        case .unknown: return "questionmark.circle"
        }
    }

    public var accentColor: Color {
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
        case .pillowcase: return .pink
        case .mixdrop: return .orange
        case .streamable: return .blue
        case .doodstream: return .yellow
        case .unknown: return .secondary
        }
    }

    public var recommendedThreads: Int {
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
        case .pillowcase: return 8
        case .mixdrop: return 8
        case .streamable: return 8
        case .doodstream: return 8
        case .unknown: return 4
        }
    }

    public var badgeNote: String {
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
        case .pillowcase: return "Direct Pillowcase Audio CDN Link"
        case .mixdrop: return "Direct Mixdrop MP4 Stream"
        case .streamable: return "Direct Streamable MP4 CDN Link"
        case .doodstream: return "Direct DoodStream Tokenized MP4 Link"
        case .unknown: return "Unsupported Host"
        }
    }

    public static func detect(from urlString: String) -> SupportedHost {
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
        } else if lower.contains("pillows.su/") || lower.contains("pillowcase.su/") {
            return .pillowcase
        } else if lower.contains("mixdrop.") || lower.contains("m1xdrop.") || lower.contains("mixdrp.") || lower.contains("mixdroop.") || lower.contains("mdy48tn97.com/") {
            return .mixdrop
        } else if lower.contains("streamable.com/") {
            return .streamable
        } else if lower.contains("doodstream.com/")
            || lower.contains("dood.la/") || lower.contains("dood.ws/") || lower.contains("dood.sh/")
            || lower.contains("dood.so/") || lower.contains("dood.pm/") || lower.contains("dood.wf/")
            || lower.contains("dood.re/") || lower.contains("dood.yt/") || lower.contains("dood.to/")
            || lower.contains("dood.cx/") || lower.contains("dood.li/") || lower.contains("dood.watch/")
            || lower.contains("dood.stream/") || lower.contains("do0od.com/") || lower.contains("d0o0d.com/")
            || lower.contains("d0000d.com/") || lower.contains("d000d.com/") || lower.contains("ds2play.com/")
            || lower.contains("ds2video.com/") || lower.contains("myvidplay.com/") || lower.contains("vidply.com/")
            || lower.contains("doply.net/") {
            return .doodstream
        }
        return .unknown
    }
}
