import DownloadsCore
import CommonCrypto
import CryptoKit
import Foundation

actor LinkResolverEngine {
    static let shared = LinkResolverEngine()

    private let chromeUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36"

    private var gofileTokens: [String] = [
        "xzyRJtT8MQ9W7aI7T659VimNKi7Xs5kr",
        "JW2rZB0GC2Rsw7CwScVZSMriPocMny54",
        "Ek4z9o7K5e2fwPJFAywm6tOSD3T70dqg"
    ]

    private lazy var directSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            nil
        }
    }

    private lazy var noRedirectDelegate = NoRedirectDelegate()

    private lazy var noRedirectSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.httpCookieStorage = directSession.configuration.httpCookieStorage
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config, delegate: noRedirectDelegate, delegateQueue: nil)
    }()

    private func performNoRedirectRequest(_ request: URLRequest) async throws -> (Data, HTTPURLResponse?) {
        let (data, response) = try await noRedirectSession.data(for: request)
        return (data, response as? HTTPURLResponse)
    }

    private func makeBrowserRequest(url: URL, referer: String? = nil, origin: String? = nil) -> URLRequest {
        var req = URLRequest(url: url)
        req.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        if let referer { req.setValue(referer, forHTTPHeaderField: "Referer") }
        if let origin { req.setValue(origin, forHTTPHeaderField: "Origin") }
        return req
    }

    func resolve(
        item: ResolvedFileItem,
        password: String? = nil,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        switch item.host {
        case .fichier:
            return try await resolve1fichier(item: item, onProgress: onProgress)
        case .vikingfile:
            return try await resolveVikingFile(item: item, onProgress: onProgress)
        case .pixeldrain:
            return try await resolvePixeldrain(item: item, onProgress: onProgress)
        case .buzzheavier:
            return try await resolveBuzzheavier(item: item, onProgress: onProgress)
        case .fuckingfast:
            return try await resolveFuckingFast(item: item, onProgress: onProgress)
        case .datanodes:
            return try await resolveDataNodes(item: item, onProgress: onProgress)
        case .dropdrive:
            return try await resolveDropDrive(item: item, password: password, onProgress: onProgress)
        case .rootz:
            return try await resolveRootz(item: item, password: password, onProgress: onProgress)
        case .sendcm:
            return try await resolveSendCm(item: item, onProgress: onProgress)
        case .akirabox:
            return try await resolveAkiraBox(item: item, onProgress: onProgress)
        case .krakenfiles:
            return try await resolveKrakenFiles(item: item, onProgress: onProgress)
        case .qiwi:
            return try await resolveQiwi(item: item, onProgress: onProgress)
        case .megadb:
            return try await resolveMegaDB(item: item, onProgress: onProgress)
        case .mediafire:
            return try await resolveMediaFire(item: item, onProgress: onProgress)
        case .gofile:
            return try await resolveGofile(item: item, password: password, onProgress: onProgress)
        case .fileditch:
            return try await resolveFileDitch(item: item, onProgress: onProgress)
        case .workupload:
            return try await resolveWorkupload(item: item, onProgress: onProgress)
        case .internetArchive:
            return try await resolveInternetArchive(item: item, onProgress: onProgress)
        case .catbox:
            return try await resolveCatbox(item: item, onProgress: onProgress)
        case .dropbox:
            return try await resolveDropbox(item: item, onProgress: onProgress)
        case .github:
            return try await resolveGitHub(item: item, onProgress: onProgress)
        case .huggingface:
            return try await resolveHuggingFace(item: item, onProgress: onProgress)
        case .filesyard:
            return try await resolveFilesYard(item: item, onProgress: onProgress)
        case .filekeeper:
            return try await resolveFileKeeper(item: item, onProgress: onProgress)
        case .mocha:
            return try await resolveMocha(item: item, password: password, onProgress: onProgress)
        case .mega:
            return try await resolveMega(item: item, onProgress: onProgress)
        case .uploadhaven:
            return try await resolveUploadHaven(item: item, onProgress: onProgress)
        case .pillowcase:
            return try await resolvePillowcase(item: item, onProgress: onProgress)
        case .mixdrop:
            return try await resolveMixdrop(item: item, onProgress: onProgress)
        case .streamable:
            return try await resolveStreamable(item: item, onProgress: onProgress)
        case .doodstream:
            return try await resolveDoodStream(item: item, onProgress: onProgress)
        case .unknown:
            throw NSError(domain: "LinkResolver", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Unsupported URL host. Supported hosts: 1fichier, AkiraBox, Buzzheavier, Catbox, DataNodes, DoodStream, Dropbox, DropDrive, FileDitch, FileKeeper, FilesYard, FuckingFast, GitHub, Gofile, Hugging Face, Internet Archive, KrakenFiles, MediaFire, MEGA, MegaDB, Mixdrop, Mocha, Pillowcase, Pixeldrain, Qiwi, Rootz, Send.cm, Streamable, UploadHaven, VikingFile, Workupload."
            ])
        }
    }

    // MARK: - 1fichier Resolver

    private func resolve1fichier(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        await onProgress("Fetching file metadata from 1fichier…")
        guard let url = URL(string: item.sourceURL) else {
            throw URLError(.badURL)
        }

        var fileName = item.fileName
        var sizeText = item.sizeText

        var getReq = URLRequest(url: url)
        getReq.httpMethod = "GET"
        getReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        if let (getData, _) = try? await performRequest(getReq),
           let getHTML = String(data: getData, encoding: .utf8) {
            if let nameMatch = firstMatch(pattern: #"<span class="tier-name">([^<]+)</span>"#, in: getHTML) {
                fileName = htmlDecode(nameMatch)
            }
            if let sizeMatch = firstMatch(pattern: #"<span class="tier-feat">([^<]+)</span>"#, in: getHTML) {
                sizeText = htmlDecode(sizeMatch)
            }
        }

        await onProgress("Bypassing countdown timer via direct POST…")
        var postReq = URLRequest(url: url)
        postReq.httpMethod = "POST"
        postReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        postReq.setValue(item.sourceURL, forHTTPHeaderField: "Referer")
        postReq.setValue("https://1fichier.com", forHTTPHeaderField: "Origin")
        postReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        postReq.httpBody = Data()

        let (postData, _) = try await performRequest(postReq)
        guard let postHTML = String(data: postData, encoding: .utf8) else {
            throw NSError(domain: "1fichier", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Invalid response from 1fichier."
            ])
        }

        let patterns = [
            #"<a[^>]*href=["'](https?://[a-zA-Z0-9-]+\.1fichier\.com/[^"']+)["'][^>]*class=["'][^"']*btn-orange"#,
            #"<a[^>]*class=["'][^"']*btn-orange[^"']*["'][^>]*href=["'](https?://[a-zA-Z0-9-]+\.1fichier\.com/[^"']+)["']"#,
            #"href=["'](https?://[a-zA-Z0-9-]+-\d+\.1fichier\.com/[^"']+)["']"#
        ]

        var directLink: String?
        for pat in patterns {
            if let match = firstMatch(pattern: pat, in: postHTML), !match.contains("img.1fichier.com") {
                directLink = htmlDecode(match)
                break
            }
        }

        guard let finalLink = directLink else {
            throw NSError(domain: "1fichier", code: 429, userInfo: [
                NSLocalizedDescriptionKey: "1fichier did not return a direct link (cooldown or invalid file)."
            ])
        }

        var resolved = item
        resolved.fileName = fileName
        resolved.sizeText = sizeText
        resolved.directURL = finalLink
        resolved.refererURL = item.sourceURL
        resolved.resumability = .singleStreamOnly(
            reason: "1fichier free links are single-connection (1×) and single-use; pausing or opening multiple connections invalidates the token."
        )
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - VikingFile Resolver

    private func resolveVikingFile(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let normalizedURLString: String
        if item.sourceURL.contains("vik1ngfile.site/f/") {
            normalizedURLString = item.sourceURL.replacingOccurrences(of: "vik1ngfile.site/f/", with: "vikingfile.com/f/")
        } else {
            normalizedURLString = item.sourceURL
        }

        await onProgress("Resolving VikingFile mirror & page…")
        guard let initialURL = URL(string: normalizedURLString) else { throw URLError(.badURL) }
        let (pageData, pageResp) = try await performRequest(makeBrowserRequest(url: initialURL))
        let httpResp = pageResp as? HTTPURLResponse
        let finalPageURL = httpResp?.url?.absoluteString ?? normalizedURLString
        let pageHTML = String(data: pageData, encoding: .utf8) ?? ""

        if httpResp?.statusCode == 404 || pageHTML.localizedCaseInsensitiveContains("<title>File not found</title>") {
            throw NSError(domain: "VikingFile", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "VikingFile file not found or removed."
            ])
        }

        let detectedSitekey = firstMatch(pattern: #"data-sitekey=["']([^"']+)["']"#, in: pageHTML)
            ?? firstMatch(pattern: #"sitekey\s*:\s*["']([^"']+)["']"#, in: pageHTML)
            ?? "0x4AAAAAAAgbsMNBuk2d3Qp6"

        await onProgress("Solving Cloudflare Turnstile in WebKit…")
        let turnstileToken = try await WebKitSolver.shared.solveVikingTurnstile(
            pageURL: finalPageURL,
            sitekey: detectedSitekey
        )

        await onProgress("Exchanging Turnstile token for direct CDN link…")
        let postData = try await postVikingTurnstileToken(pageURL: finalPageURL, token: turnstileToken)

        guard let json = try? JSONSerialization.jsonObject(with: postData) as? [String: Any] else {
            throw NSError(domain: "VikingFile", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Unexpected response from VikingFile API."
            ])
        }

        if let err = json["error"] as? String {
            throw NSError(domain: "VikingFile", code: 403, userInfo: [
                NSLocalizedDescriptionKey: "VikingFile error: \(err)"
            ])
        }

        let directCDN = json["direct-link"] as? String
        let redirectLink = json["link"] as? String
        guard let primaryLink = directCDN ?? redirectLink else {
            throw NSError(domain: "VikingFile", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "No direct link found in VikingFile response."
            ])
        }

        var fileName = item.fileName
        if let urlObj = URL(string: primaryLink) {
            let decodedName = urlObj.lastPathComponent.removingPercentEncoding ?? urlObj.lastPathComponent
            if !decodedName.isEmpty {
                fileName = decodedName
            }
        }

        var entries: [ArchiveEntry] = []
        var totalArchiveBytes: Int64 = 0
        if let archiveBase = json["linkArchive"] as? String,
           let filesArray = json["files"] as? [[String: Any]] {
            for f in filesArray {
                if let name = f["name"] as? String {
                    let sz = (f["size"] as? NSNumber)?.int64Value ?? 0
                    totalArchiveBytes += sz
                    let encodedPath = name.components(separatedBy: "/").map {
                        $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0
                    }.joined(separator: "/")
                    entries.append(ArchiveEntry(
                        name: name,
                        sizeBytes: sz,
                        directURL: archiveBase + encodedPath
                    ))
                }
            }
        }

        await onProgress("Verifying byte-range resume & size headers…")
        let probe = await probeDirectURLHeaders(urlString: primaryLink)
        let finalBytes = probe.contentLength ?? (totalArchiveBytes > 0 ? totalArchiveBytes : nil)
        let sizeText = finalBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeText = sizeText
        resolved.sizeBytes = finalBytes
        resolved.directURL = primaryLink
        resolved.alternateURL = (directCDN != nil && redirectLink != nil) ? redirectLink : nil
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.archiveEntries = entries
        resolved.status = .resolved
        return [resolved]
    }

    private func postVikingTurnstileToken(pageURL: String, token: String) async throws -> Data {
        guard let url = URL(string: pageURL) else { throw URLError(.badURL) }
        let origin = "\(url.scheme ?? "https")://\(url.host ?? "vikingfile.com")"

        var postReq = makeBrowserRequest(url: url, referer: pageURL, origin: origin)
        postReq.httpMethod = "POST"
        postReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let encodedToken = token.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_."))) ?? token
        postReq.httpBody = "cf-turnstile-response=\(encodedToken)".data(using: .utf8)
        let (data, _) = try await performRequest(postReq)
        return data
    }

    // MARK: - FileDitch Resolver

    private func resolveFileDitch(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        await onProgress("Solving FileDitch Turnstile & Proof-of-Work in WebKit…")
        let result = try await WebKitSolver.shared.solveFileDitchPage(pageURL: item.sourceURL)

        await onProgress("Probing storage node for size & resume support…")
        let probe = await probeDirectURLHeaders(urlString: result.directURL)
        let finalBytes = probe.contentLength
        let sizeText = finalBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? result.sizeText

        var resolved = item
        resolved.fileName = probe.fileName ?? result.fileName
        resolved.sizeText = sizeText
        resolved.sizeBytes = finalBytes
        resolved.directURL = result.directURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 4)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - Gofile Resolver

    private func computeGofileWT(token: String) -> String {
        let timeSlot = Int(Date().timeIntervalSince1970) / 14400
        let raw = "\(chromeUA)::en-US::\(token)::\(timeSlot)::12af056dacea0b"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func resolveGofile(
        item: ResolvedFileItem,
        password: String?,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        guard let url = URL(string: item.sourceURL) else {
            throw URLError(.badURL)
        }
        let contentID = url.lastPathComponent
        guard !contentID.isEmpty && contentID != "d" else {
            throw NSError(domain: "Gofile", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid Gofile URL. Expected https://gofile.io/d/<id>"
            ])
        }

        await onProgress("Authenticating guest session with Gofile API…")
        return try await resolveGofileViaURLSession(sourceItem: item, contentID: contentID, password: password)
    }

    private func resolveGofileViaURLSession(
        sourceItem: ResolvedFileItem,
        contentID: String,
        password: String?
    ) async throws -> [ResolvedFileItem] {
        var query = "page=1&pageSize=100&sortField=name&sortDirection=1"
        if let pwd = password, !pwd.isEmpty {
            let hash = SHA256.hash(data: Data(pwd.utf8)).map { String(format: "%02x", $0) }.joined()
            query += "&password=\(hash)"
        }
        guard let apiURL = URL(string: "https://api.gofile.io/contents/\(contentID)?\(query)") else {
            throw URLError(.badURL)
        }

        var candidateTokens = gofileTokens
        if let accURL = URL(string: "https://api.gofile.io/accounts") {
            var accReq = URLRequest(url: accURL)
            accReq.httpMethod = "POST"
            accReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
            accReq.setValue("https://gofile.io", forHTTPHeaderField: "Origin")
            accReq.setValue("https://gofile.io/", forHTTPHeaderField: "Referer")
            if let (accData, _) = try? await directSession.data(for: accReq),
               let accJSON = try? JSONSerialization.jsonObject(with: accData) as? [String: Any],
               accJSON["status"] as? String == "ok",
               let dataDict = accJSON["data"] as? [String: Any],
               let newTok = dataDict["token"] as? String {
                candidateTokens.insert(newTok, at: 0)
                gofileTokens.insert(newTok, at: 0)
                if let webURL = URL(string: "https://api.gofile.io/accounts/website") {
                    var webReq = URLRequest(url: webURL)
                    webReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
                    webReq.setValue("Bearer \(newTok)", forHTTPHeaderField: "Authorization")
                    webReq.setValue("https://gofile.io", forHTTPHeaderField: "Origin")
                    webReq.setValue("https://gofile.io/", forHTTPHeaderField: "Referer")
                    _ = try? await directSession.data(for: webReq)
                }
            }
        }

        for tok in candidateTokens {
            let wt = computeGofileWT(token: tok)
            var req = URLRequest(url: apiURL)
            req.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
            req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
            req.setValue("en-US", forHTTPHeaderField: "X-BL")
            req.setValue(wt, forHTTPHeaderField: "X-Website-Token")
            req.setValue("https://gofile.io", forHTTPHeaderField: "Origin")
            req.setValue("https://gofile.io/", forHTTPHeaderField: "Referer")

            let (data, _) = try await directSession.data(for: req)
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["status"] as? String == "ok",
                  let dataDict = json["data"] as? [String: Any] else {
                continue
            }

            return parseGofileChildren(sourceItem: sourceItem, dataDict: dataDict, token: tok)
        }

        throw NSError(domain: "Gofile", code: 502, userInfo: [
            NSLocalizedDescriptionKey: "Could not reach api.gofile.io."
        ])
    }

    private func parseGofileChildren(
        sourceItem: ResolvedFileItem,
        dataDict: [String: Any],
        token: String
    ) -> [ResolvedFileItem] {
        var results: [ResolvedFileItem] = []

        if let children = dataDict["children"] as? [String: Any] {
            let sortedChildren = children.values.compactMap { $0 as? [String: Any] }.sorted {
                ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "")
            }
            for child in sortedChildren {
                guard (child["type"] as? String) == "file",
                      let link = child["link"] as? String else { continue }
                let name = child["name"] as? String ?? sourceItem.fileName
                let sizeBytes = (child["size"] as? NSNumber)?.int64Value ?? 0
                let md5 = child["md5"] as? String

                let item = ResolvedFileItem(
                    id: results.isEmpty ? sourceItem.id : UUID(),
                    sourceURL: sourceItem.sourceURL,
                    host: .gofile,
                    fileName: name,
                    sizeText: sizeBytes > 0 ? ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) : "—",
                    sizeBytes: sizeBytes > 0 ? sizeBytes : nil,
                    directURL: link,
                    cookieToken: token,
                    md5Hash: md5,
                    refererURL: "https://gofile.io/",
                    resumability: .resumable(maxThreads: 8),
                    status: .resolved,
                    addedAt: sourceItem.addedAt
                )
                results.append(item)
            }
        } else if let link = dataDict["link"] as? String {
            let name = dataDict["name"] as? String ?? sourceItem.fileName
            let sizeBytes = (dataDict["size"] as? NSNumber)?.int64Value ?? 0
            let md5 = dataDict["md5"] as? String
            var item = sourceItem
            item.fileName = name
            item.sizeBytes = sizeBytes > 0 ? sizeBytes : nil
            item.sizeText = sizeBytes > 0 ? ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) : "—"
            item.directURL = link
            item.cookieToken = token
            item.md5Hash = md5
            item.refererURL = "https://gofile.io/"
            item.resumability = .resumable(maxThreads: 8)
            item.status = .resolved
            results.append(item)
        }

        return results
    }

    // MARK: - Pixeldrain Resolver

    private func resolvePixeldrain(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        guard let url = URL(string: item.sourceURL) else {
            throw URLError(.badURL)
        }
        let pathParts = url.pathComponents.filter { $0 != "/" }

        // Check if this is a Pixeldrain list/folder (/l/<listID>)
        if let lIndex = pathParts.firstIndex(of: "l"), lIndex + 1 < pathParts.count {
            let listID = pathParts[lIndex + 1]
            await onProgress("Fetching Pixeldrain folder list (\(listID))…")
            guard let listAPI = URL(string: "https://pixeldrain.com/api/list/\(listID)") else {
                throw URLError(.badURL)
            }
            var req = URLRequest(url: listAPI)
            req.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
            let (data, _) = try await performRequest(req)
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let files = json["files"] as? [[String: Any]], !files.isEmpty else {
                throw NSError(domain: "Pixeldrain", code: 404, userInfo: [
                    NSLocalizedDescriptionKey: "Pixeldrain list not found or empty."
                ])
            }

            var results: [ResolvedFileItem] = []
            for f in files {
                guard let fid = f["id"] as? String else { continue }
                let name = f["name"] as? String ?? fid
                let sizeBytes = (f["size"] as? NSNumber)?.int64Value ?? 0
                let sha256 = f["hash_sha256"] as? String
                let direct = "https://pixeldrain.com/api/file/\(fid)?download"
                let entry = ResolvedFileItem(
                    id: results.isEmpty ? item.id : UUID(),
                    sourceURL: "https://pixeldrain.com/u/\(fid)",
                    host: .pixeldrain,
                    fileName: name,
                    sizeText: sizeBytes > 0 ? ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) : "—",
                    sizeBytes: sizeBytes > 0 ? sizeBytes : nil,
                    directURL: direct,
                    md5Hash: sha256,
                    resumability: .resumable(maxThreads: 8),
                    status: .resolved,
                    addedAt: item.addedAt
                )
                results.append(entry)
            }
            return results
        }

        // Single file (/u/<id> or /api/file/<id>)
        let fileID: String
        if let uIndex = pathParts.firstIndex(of: "u"), uIndex + 1 < pathParts.count {
            fileID = pathParts[uIndex + 1]
        } else if let fIndex = pathParts.firstIndex(of: "file"), fIndex + 1 < pathParts.count {
            fileID = pathParts[fIndex + 1]
        } else if let last = pathParts.last, !last.isEmpty {
            fileID = last
        } else {
            throw NSError(domain: "Pixeldrain", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Could not extract file ID from Pixeldrain URL."
            ])
        }

        await onProgress("Querying Pixeldrain API for \(fileID)…")
        guard let infoURL = URL(string: "https://pixeldrain.com/api/file/\(fileID)/info") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: infoURL)
        req.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await performRequest(req)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "Pixeldrain", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Invalid JSON response from Pixeldrain API."
            ])
        }
        if let success = json["success"] as? Bool, !success {
            let msg = json["message"] as? String ?? "Pixeldrain file not found."
            throw NSError(domain: "Pixeldrain", code: 404, userInfo: [
                NSLocalizedDescriptionKey: msg
            ])
        }

        let name = json["name"] as? String ?? item.fileName
        let sizeBytes = (json["size"] as? NSNumber)?.int64Value
        let sha256 = json["hash_sha256"] as? String
        let directURL = "https://pixeldrain.com/api/file/\(fileID)?download"

        var resolved = item
        resolved.fileName = name
        resolved.sizeBytes = sizeBytes
        resolved.sizeText = sizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        resolved.directURL = directURL
        resolved.md5Hash = sha256
        resolved.resumability = .resumable(maxThreads: 8)
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - Buzzheavier Resolver

    private func resolveBuzzheavier(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        await onProgress("Fetching signed HTMX download token from Buzzheavier…")
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        guard let pageURL = URL(string: cleanURL),
              let scheme = pageURL.scheme,
              let host = pageURL.host else {
            throw URLError(.badURL)
        }
        let baseURL = "\(scheme)://\(host)"

        var fileName = item.fileName
        var md5Hash: String?
        var directURL: String?

        if let (pageData, _) = try? await performRequest(makeBrowserRequest(url: pageURL)),
           let html = String(data: pageData, encoding: .utf8) {
            if let title = firstMatch(pattern: "<title>([^<]+)</title>", in: html)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !title.isEmpty,
               !title.lowercased().contains("just a moment") {
                fileName = htmlDecode(title)
            }
            md5Hash = firstMatch(pattern: #"MD5:</strong><code[^>]*>([a-fA-F0-9]{32})</code>"#, in: html)?
                .trimmingCharacters(in: .whitespacesAndNewlines)

            let dlPath = firstMatch(pattern: #"hx-get="(/[^"]+/download(?:\?[^"]*)?)""#, in: html)
                ?? (pageURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty
                    ? "/download"
                    : pageURL.path.replacingOccurrences(of: "/+$", with: "", options: .regularExpression) + "/download")

            if let dlURL = URL(string: baseURL + dlPath) {
                var hxReq = makeBrowserRequest(url: dlURL, referer: cleanURL)
                hxReq.setValue("true", forHTTPHeaderField: "HX-Request")
                hxReq.setValue(cleanURL, forHTTPHeaderField: "HX-Current-URL")
                if let (_, httpResp) = try? await performNoRedirectRequest(hxReq),
                   let resp = httpResp {
                    directURL = resp.value(forHTTPHeaderField: "HX-Redirect")
                        ?? resp.value(forHTTPHeaderField: "hx-redirect")
                }
            }
        }

        if directURL == nil || directURL?.isEmpty == true || directURL == cleanURL {
            await onProgress("Bypassing Buzzheavier challenge in WebKit…")
            let wkResult = try await WebKitSolver.shared.solveBuzzheavierPage(pageURL: cleanURL)
            directURL = wkResult.directURL
            if !wkResult.fileName.isEmpty {
                fileName = wkResult.fileName
            }
        }

        guard let finalDirect = directURL, !finalDirect.isEmpty, finalDirect != cleanURL else {
            throw NSError(domain: "Buzzheavier", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Buzzheavier did not return an HX-Redirect direct link."
            ])
        }

        await onProgress("Verifying Buzzheavier CDN byte-range & file size…")
        let probe = await probeDirectURLHeaders(urlString: finalDirect, referer: cleanURL)

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        resolved.directURL = finalDirect
        resolved.md5Hash = md5Hash
        resolved.refererURL = cleanURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - FuckingFast Resolver

    private func resolveFuckingFast(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let rawURL = item.sourceURL
        let cleanURL = rawURL.components(separatedBy: "#").first ?? rawURL
        guard let parsed = URL(string: cleanURL) else {
            throw URLError(.badURL)
        }

        // If already a dl.fuckingfast.co direct URL
        if parsed.host?.lowercased() == "dl.fuckingfast.co" {
            let probe = await probeDirectURLHeaders(urlString: cleanURL)
            var resolved = item
            resolved.fileName = probe.fileName ?? item.fileName
            resolved.sizeBytes = probe.contentLength
            resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
            resolved.directURL = cleanURL
            resolved.resumability = .resumable(maxThreads: 8)
            resolved.status = .resolved
            return [resolved]
        }

        await onProgress("Resolving FuckingFast link in WebKit…")
        let result = try await WebKitSolver.shared.solveFuckingFastPage(pageURL: cleanURL)

        let fragmentName = URL(string: rawURL)?.fragment?.removingPercentEncoding
        var fileName = item.fileName
        if let frag = fragmentName, !frag.isEmpty, frag.contains(".") {
            fileName = frag
        } else if !result.fileName.isEmpty && !result.fileName.lowercased().contains("just a moment") {
            fileName = htmlDecode(result.fileName)
        }
        let fallbackSize = result.sizeText
        let finalDirect = result.directURL

        await onProgress("Probing dl.fuckingfast.co CDN for byte-range & size…")
        let probe = await probeDirectURLHeaders(urlString: finalDirect, referer: cleanURL)

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? fallbackSize
        resolved.directURL = finalDirect
        resolved.refererURL = cleanURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - MediaFire Resolver

    private func resolveMediaFire(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        await onProgress("Resolving MediaFire download link…")
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        guard let pageURL = URL(string: cleanURL) else { throw URLError(.badURL) }

        var fileName = item.fileName
        var directURL: String?

        // 1. Check if URL redirects immediately (Direct Download enabled on file)
        if let (_, firstResp) = try? await performNoRedirectRequest(makeBrowserRequest(url: pageURL)),
           let loc = firstResp?.value(forHTTPHeaderField: "Location"),
           loc.contains("download"), loc.contains("mediafire.com") {
            directURL = loc
        }

        if directURL == nil,
           let (pageData, _) = try? await performRequest(makeBrowserRequest(url: pageURL)),
           let html = String(data: pageData, encoding: .utf8) {
            if let rawTitle = firstMatch(pattern: #"<div class="filename">([^<]+)</div>"#, in: html)
                ?? firstMatch(pattern: #"<title>([^<]+)</title>"#, in: html) {
                let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, trimmed != "File sharing and storage made simple" {
                    fileName = htmlDecode(trimmed)
                }
            }

            if let scrambled = firstMatch(pattern: #"data-scrambled-url="([A-Za-z0-9+/=]+)""#, in: html),
               let decodedData = Data(base64Encoded: scrambled),
               let decodedURL = String(data: decodedData, encoding: .utf8),
               !decodedURL.isEmpty {
                directURL = decodedURL
            }

            if directURL == nil {
                directURL = firstMatch(pattern: #"href="(https?://download[0-9]*\.mediafire\.com/[^"]+)""#, in: html)
            }

            if directURL == nil,
               let jwt = firstMatch(pattern: #"data-security-token="(eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)""#, in: html),
               let dlEndpoint = URL(string: "https://www.mediafire.com/download_link.php") {
                var postReq = makeBrowserRequest(url: dlEndpoint, referer: cleanURL)
                postReq.httpMethod = "POST"
                postReq.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
                postReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                let encoded = jwt.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? jwt
                postReq.httpBody = "security_token=\(encoded)".data(using: .utf8)
                if let (dlData, _) = try? await performRequest(postReq),
                   let json = try? JSONSerialization.jsonObject(with: dlData) as? [String: Any],
                   let urlStr = json["download_url"] as? String, !urlStr.isEmpty {
                    directURL = urlStr
                }
            }
        }

        if directURL == nil || directURL?.isEmpty == true {
            await onProgress("Bypassing MediaFire challenge in WebKit…")
            let wkResult = try await WebKitSolver.shared.solveQiwiOrMegaDBPage(pageURL: cleanURL, hostName: "MediaFire")
            directURL = wkResult.directURL
            if !wkResult.fileName.isEmpty {
                fileName = wkResult.fileName
            }
        }

        guard let finalDirect = directURL, !finalDirect.isEmpty else {
            throw NSError(domain: "MediaFire", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "Could not extract a direct MediaFire download URL (file may be removed or private)."
            ])
        }

        await onProgress("Probing MediaFire storage node for size & resume support…")
        let probe = await probeDirectURLHeaders(urlString: finalDirect, referer: cleanURL)

        // Fallback filename from URL path if still generic
        if let urlObj = URL(string: finalDirect) {
            let lastComp = urlObj.lastPathComponent.removingPercentEncoding ?? urlObj.lastPathComponent
            if !lastComp.isEmpty && lastComp != "file" {
                fileName = probe.fileName ?? lastComp
            }
        }

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        resolved.directURL = finalDirect
        resolved.refererURL = cleanURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - DataNodes Resolver

    private func resolveDataNodes(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        let pathParts = URL(string: cleanURL)?.pathComponents.filter { $0 != "/" } ?? []
        let fileCode = pathParts.first ?? ""
        guard !fileCode.isEmpty else {
            throw NSError(domain: "DataNodes", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid DataNodes URL."
            ])
        }

        await onProgress("Requesting DataNodes download session…")
        let dnConfig = URLSessionConfiguration.ephemeral
        dnConfig.httpCookieAcceptPolicy = .always
        dnConfig.httpShouldSetCookies = true
        let dnSession = URLSession(configuration: dnConfig)
        defer { dnSession.invalidateAndCancel() }

        guard let startURL = URL(string: cleanURL) else { throw URLError(.badURL) }
        var req0 = URLRequest(url: startURL)
        req0.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        let (data0, resp0) = try await dnSession.data(for: req0)
        let html0 = String(data: data0, encoding: .utf8) ?? ""
        let pageURL = (resp0 as? HTTPURLResponse)?.url ?? URL(string: "https://datanodes.to/download")!

        let formHTML = firstMatch(pattern: #"<form[^>]*id="downloadForm"[^>]*>([\s\S]*?)</form>"#, in: html0) ?? html0
        let fnameRaw = firstMatch(pattern: #"name="fname"\s+value="([^"]+)""#, in: formHTML)
            ?? (pathParts.count > 1 ? pathParts[1] : fileCode)
        let fname = htmlDecode(fnameRaw)

        let formEncode: ([(String, String)]) -> Data = { pairs in
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
            let encoded = pairs.map { k, v in
                let ek = k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k
                let ev = v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
                return "\(ek)=\(ev)"
            }.joined(separator: "&")
            return encoded.data(using: .utf8) ?? Data()
        }

        var req1 = URLRequest(url: pageURL)
        req1.httpMethod = "POST"
        req1.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        req1.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req1.setValue(pageURL.absoluteString, forHTTPHeaderField: "Referer")
        req1.setValue("https://datanodes.to", forHTTPHeaderField: "Origin")
        req1.httpBody = formEncode([
            ("op", "download1"),
            ("usr_login", ""),
            ("id", fileCode),
            ("fname", fname),
            ("referer", ""),
            ("method_free", "Free Download >>")
        ])
        let (data1, _) = try await dnSession.data(for: req1)
        let req1Time = Date()
        let html1 = String(data: data1, encoding: .utf8) ?? ""

        let randVal = firstMatch(pattern: #"rand="([^"]+)""#, in: html1) ?? ""
        let dlTok = firstMatch(pattern: #"dl-token="([^"]+)""#, in: html1) ?? ""
        let fallbackSize = firstMatch(pattern: #"<meta property="og:title" content="[^"]*\(([^)]+)\)">"#, in: html1)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? item.sizeText
        let fileName = fname.isEmpty ? item.fileName : fname

        await onProgress("Solving DataNodes Turnstile challenge…")
        let turnstileToken = try await WebKitSolver.shared.solveVikingTurnstile(
            pageURL: "https://datanodes.to/download",
            sitekey: "0x4AAAAAAD8U9nktqncPIkBM"
        )

        let remaining = 5.3 - Date().timeIntervalSince(req1Time)
        if remaining > 0 {
            await onProgress("Waiting \(Int(ceil(remaining)))s for DataNodes countdown…")
            try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
        }

        await onProgress("Exchanging DataNodes token for direct URL…")
        var req2 = URLRequest(url: pageURL)
        req2.httpMethod = "POST"
        req2.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        req2.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req2.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req2.setValue(pageURL.absoluteString, forHTTPHeaderField: "Referer")
        req2.setValue("https://datanodes.to", forHTTPHeaderField: "Origin")
        req2.setValue("1", forHTTPHeaderField: "X-Dn-Dl")
        req2.httpBody = formEncode([
            ("op", "download2"),
            ("id", fileCode),
            ("rand", randVal),
            ("referer", pageURL.absoluteString),
            ("method_free", "Free Download >>"),
            ("method_premium", ""),
            ("g_captch__a", "1"),
            ("dl_token", dlTok),
            ("cf-turnstile-response", turnstileToken)
        ])
        let (data2, _) = try await dnSession.data(for: req2)

        var directURL: String?
        var apiError: String?
        if let json = try? JSONSerialization.jsonObject(with: data2) as? [String: Any] {
            if let rawURL = json["url"] as? String, !rawURL.isEmpty {
                directURL = rawURL.removingPercentEncoding ?? rawURL
            }
            if let err = json["error"] as? String, !err.isEmpty {
                apiError = err
            }
        }

        guard let finalDirect = directURL, !finalDirect.isEmpty else {
            throw NSError(domain: "DataNodes", code: 500, userInfo: [
                NSLocalizedDescriptionKey: apiError ?? "DataNodes did not return a direct download URL."
            ])
        }

        await onProgress("Probing DataNodes storage server for byte-range & size…")
        let probe = await probeDirectURLHeaders(urlString: finalDirect, referer: "https://datanodes.to/download")

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? fallbackSize
        resolved.directURL = finalDirect
        resolved.refererURL = "https://datanodes.to/download"
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - DropDrive Resolver

    private func resolveDropDrive(
        item: ResolvedFileItem,
        password: String?,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        guard let url = URL(string: item.sourceURL) else {
            throw URLError(.badURL)
        }
        let pathParts = url.pathComponents.filter { $0 != "/" }
        let shortCode = pathParts.last ?? ""
        guard !shortCode.isEmpty && shortCode != "d" else {
            throw NSError(domain: "DropDrive", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid DropDrive URL. Expected https://dropdrive.rip/d/<id>"
            ])
        }

        // Extract ?pwd= query param if present, otherwise use password field
        var pwd = password ?? ""
        if pwd.isEmpty, let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let qPwd = comps.queryItems?.first(where: { $0.name == "pwd" })?.value {
            pwd = qPwd
        }

        let canonicalPageURL = "https://dropdrive.rip/d/\(shortCode)"
        await onProgress("Checking DropDrive verification requirements…")
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.httpCookieAcceptPolicy = .always
        sessionConfig.httpShouldSetCookies = true
        let ddSession = URLSession(configuration: sessionConfig)
        defer { ddSession.invalidateAndCancel() }

        var challengeReq = URLRequest(url: URL(string: "https://dropdrive.rip/api/captcha/challenge")!)
        challengeReq.httpMethod = "POST"
        challengeReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        challengeReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        challengeReq.setValue("https://dropdrive.rip", forHTTPHeaderField: "Origin")
        challengeReq.setValue(canonicalPageURL, forHTTPHeaderField: "Referer")
        challengeReq.httpBody = try JSONSerialization.data(withJSONObject: ["scope": "download"])

        let verificationPayload: [String: Any]
        if let (chalData, _) = try? await ddSession.data(for: challengeReq),
           let chalJson = try? JSONSerialization.jsonObject(with: chalData) as? [String: Any],
           (chalJson["success"] as? Bool) == true,
           let challenge = chalJson["challenge"] as? [String: Any],
           let chalToken = challenge["token"] as? String,
           let seed = challenge["seed"] as? String,
           let count = challenge["count"] as? Int,
           let difficulty = challenge["difficulty"] as? Int {
            await onProgress("Solving DropDrive PoW verification (\(count) challenges)…")
            let nonces = await Self.solveDropDrivePoW(seed: seed, count: count, difficulty: difficulty)
            verificationPayload = [
                "pow_solution": [
                    "token": chalToken,
                    "nonces": nonces
                ]
            ]
        } else {
            await onProgress("Solving DropDrive Turnstile verification…")
            let turnstileToken = try await WebKitSolver.shared.solveVikingTurnstile(
                pageURL: canonicalPageURL,
                sitekey: "0x4AAAAAAFWGUrSlc_hijW0Z"
            )
            verificationPayload = ["turnstile_token": turnstileToken]
        }

        await onProgress("Requesting 24-hour signed token from DropDrive API…")

        var infoComps = URLComponents(string: "https://dropdrive.rip/api/files/\(shortCode)")!
        var infoQuery = [URLQueryItem(name: "view", value: "1")]
        if !pwd.isEmpty { infoQuery.append(URLQueryItem(name: "pwd", value: pwd)) }
        infoComps.queryItems = infoQuery

        var infoReq = URLRequest(url: infoComps.url!)
        infoReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        infoReq.setValue(canonicalPageURL, forHTTPHeaderField: "Referer")
        let (infoData, _) = try await ddSession.data(for: infoReq)
        guard let infoJson = try? JSONSerialization.jsonObject(with: infoData) as? [String: Any] else {
            throw NSError(domain: "DropDrive", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Unexpected response from DropDrive metadata API."
            ])
        }
        if let err = infoJson["error"] as? String, !err.isEmpty {
            throw NSError(domain: "DropDrive", code: 403, userInfo: [
                NSLocalizedDescriptionKey: err
            ])
        }
        guard let fid = infoJson["id"] as? String, !fid.isEmpty else {
            throw NSError(domain: "DropDrive", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "DropDrive file ID missing."
            ])
        }

        let fileName = (infoJson["name"] as? String) ?? (infoJson["originalName"] as? String) ?? item.fileName
        var sizeBytes: Int64?
        if let szNum = infoJson["size"] as? NSNumber, szNum.int64Value > 0 {
            sizeBytes = szNum.int64Value
        } else if let szStr = infoJson["size"] as? String, let sz = Int64(szStr), sz > 0 {
            sizeBytes = sz
        }

        var verifyReq = URLRequest(url: URL(string: "https://dropdrive.rip/api/files/download-verification")!)
        verifyReq.httpMethod = "POST"
        verifyReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        verifyReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        verifyReq.setValue("https://dropdrive.rip", forHTTPHeaderField: "Origin")
        verifyReq.setValue(canonicalPageURL, forHTTPHeaderField: "Referer")
        verifyReq.httpBody = try JSONSerialization.data(withJSONObject: verificationPayload)
        _ = try await ddSession.data(for: verifyReq)

        var tokenReq = URLRequest(url: URL(string: "https://dropdrive.rip/api/files/\(fid)/token")!)
        tokenReq.httpMethod = "POST"
        tokenReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        tokenReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        tokenReq.setValue("https://dropdrive.rip", forHTTPHeaderField: "Origin")
        tokenReq.setValue(canonicalPageURL, forHTTPHeaderField: "Referer")
        tokenReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "pwd": pwd,
            "storageServerId": NSNull(),
            "purpose": "download"
        ])
        let (tokenData, _) = try await ddSession.data(for: tokenReq)
        let tokenJson = (try? JSONSerialization.jsonObject(with: tokenData) as? [String: Any]) ?? [:]
        let apiError = tokenJson["error"] as? String
        let directURL = tokenJson["downloadUrl"] as? String

        guard let finalDirect = directURL, !finalDirect.isEmpty else {
            throw NSError(domain: "DropDrive", code: 500, userInfo: [
                NSLocalizedDescriptionKey: apiError ?? "DropDrive did not return a downloadUrl."
            ])
        }

        await onProgress("Verifying DropDrive CDN byte-range support…")
        let probe = await probeDirectURLHeaders(urlString: finalDirect, referer: canonicalPageURL)
        let finalBytes = sizeBytes ?? probe.contentLength

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = finalBytes
        resolved.sizeText = finalBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        resolved.directURL = finalDirect
        resolved.refererURL = canonicalPageURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - Rootz Resolver

    private func resolveRootz(
        item: ResolvedFileItem,
        password: String?,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        guard let url = URL(string: item.sourceURL) else {
            throw URLError(.badURL)
        }
        let pathParts = url.pathComponents.filter { $0 != "/" }
        let shortCode = pathParts.last ?? ""
        guard !shortCode.isEmpty && shortCode != "d" && shortCode != "download" else {
            throw NSError(domain: "Rootz", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid Rootz URL. Expected https://www.rootz.so/d/<id>"
            ])
        }

        await onProgress("Resolving Rootz Alcyone CDN redirect…")
        let pageURLString = "https://www.rootz.so/d/\(shortCode)"
        var fileName = item.fileName
        var directURL: String?

        if let pageURL = URL(string: pageURLString),
           let (pageData, _) = try? await performRequest(makeBrowserRequest(url: pageURL)),
           let html = String(data: pageData, encoding: .utf8),
           let title = firstMatch(pattern: "<title>([^<]+)</title>", in: html)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty,
           !title.lowercased().contains("rootz"),
           !title.lowercased().contains("404") {
            fileName = htmlDecode(title)
        }

        var dlToken = ""
        if let pwd = password, !pwd.isEmpty,
           let verifyURL = URL(string: "https://www.rootz.so/api/files/verify-download") {
            var verifyReq = makeBrowserRequest(url: verifyURL, referer: pageURLString, origin: "https://www.rootz.so")
            verifyReq.httpMethod = "POST"
            verifyReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            verifyReq.httpBody = try? JSONSerialization.data(withJSONObject: ["shortId": shortCode, "password": pwd])
            if let (verifyData, _) = try? await performRequest(verifyReq),
               let json = try? JSONSerialization.jsonObject(with: verifyData) as? [String: Any],
               let tok = json["token"] as? String {
                dlToken = tok
            }
        }

        var proxyURLString = "https://www.rootz.so/api/files/proxy-download/\(shortCode)"
        if !dlToken.isEmpty {
            let encoded = dlToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? dlToken
            proxyURLString += "?download_token=\(encoded)"
        }
        if let proxyURL = URL(string: proxyURLString),
           let (_, httpResp) = try? await performNoRedirectRequest(makeBrowserRequest(url: proxyURL, referer: pageURLString)),
           let location = httpResp?.value(forHTTPHeaderField: "Location"), !location.isEmpty {
            directURL = location
            if fileName == item.fileName,
               let comps = URLComponents(string: location),
               let fn = comps.queryItems?.first(where: { $0.name == "filename" })?.value,
               !fn.isEmpty {
                fileName = htmlDecode(fn)
            }
        }

        guard let finalDirect = directURL, !finalDirect.isEmpty else {
            throw NSError(domain: "Rootz", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "Rootz did not return a direct Alcyone CDN link (file may be removed or password-protected)."
            ])
        }

        await onProgress("Probing Rootz CDN for byte-range & file size…")
        let probe = await probeDirectURLHeaders(urlString: finalDirect, referer: "https://www.rootz.so/d/\(shortCode)")

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        resolved.directURL = finalDirect
        resolved.refererURL = "https://www.rootz.so/d/\(shortCode)"
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - Send.cm / Send.now Resolver

    private func resolveSendCm(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        guard let url = URL(string: item.sourceURL) else {
            throw URLError(.badURL)
        }
        let pathParts = url.pathComponents.filter { $0 != "/" }
        let fileCode = pathParts.first ?? ""
        guard !fileCode.isEmpty else {
            throw NSError(domain: "Send.cm", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid Send.cm / Send.now URL."
            ])
        }

        await onProgress("Exchanging Send.now download token for direct stream…")
        var fileName = item.fileName
        var fallbackSize = item.sizeText
        var sha256Hash: String?
        var directURL: String?

        if let pageURL = URL(string: "https://send.now/\(fileCode)"),
           let (pageData, pageResp) = try? await performRequest(makeBrowserRequest(url: pageURL)),
           let html = String(data: pageData, encoding: .utf8) {
            let finalPageURL = pageResp.url ?? pageURL
            let randVal = firstMatch(pattern: #"name="rand"\s+value="([^"]*)""#, in: html) ?? ""
            sha256Hash = firstMatch(pattern: #"title="SHA-256:\s*([a-fA-F0-9]{64})""#, in: html)
            if let modalName = firstMatch(pattern: #"<h6 class="modal-title" id="qr">([^<]+)</h6>"#, in: html)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !modalName.isEmpty {
                fileName = htmlDecode(modalName)
            }
            if let sz = firstMatch(pattern: #"id="downloadbtn"[^>]*>[\s\S]*?Download\s*\[([^\]]+)\]"#, in: html)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !sz.isEmpty {
                fallbackSize = sz
            }

            var postReq = makeBrowserRequest(url: finalPageURL, referer: finalPageURL.absoluteString, origin: "https://send.now")
            postReq.httpMethod = "POST"
            postReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let encodedRand = randVal.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? randVal
            postReq.httpBody = "op=download2&id=\(fileCode)&rand=\(encodedRand)&referer=&method_free=&method_premium=".data(using: .utf8)
            if let (_, dlResp) = try? await performNoRedirectRequest(postReq),
               let location = dlResp?.value(forHTTPHeaderField: "Location"), !location.isEmpty {
                directURL = location
                if fileName == item.fileName,
                   let directParsed = URL(string: location),
                   !directParsed.lastPathComponent.isEmpty {
                    fileName = htmlDecode(directParsed.lastPathComponent)
                }
            }
        }

        if directURL == nil || directURL?.isEmpty == true {
            await onProgress("Bypassing Send.now Cloudflare challenge in WebKit…")
            let wkResult = try await WebKitSolver.shared.solveSendCmPage(pageURL: "https://send.now/\(fileCode)")
            directURL = wkResult.directURL
            if !wkResult.fileName.isEmpty && wkResult.fileName.lowercased() != "qr code" {
                fileName = htmlDecode(wkResult.fileName)
            } else {
                fileName = ResolvedFileItem.inferFilename(from: wkResult.directURL)
            }
            if wkResult.sizeText != "—" && fallbackSize == "—" {
                fallbackSize = wkResult.sizeText
            }
        }

        guard let finalDirect = directURL, !finalDirect.isEmpty else {
            throw NSError(domain: "Send.cm", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "Send.now did not return a direct datatransfer.to stream URL."
            ])
        }

        await onProgress("Probing datatransfer.to CDN for byte-range & size…")
        let probe = await probeDirectURLHeaders(urlString: finalDirect, referer: "https://send.now/\(fileCode)")

        let urlFileName = ResolvedFileItem.inferFilename(from: finalDirect)
        let hasValidURLFileName = !urlFileName.isEmpty && urlFileName != finalDirect && urlFileName.contains(".")

        var resolved = item
        resolved.fileName = probe.fileName ?? (hasValidURLFileName ? urlFileName : fileName)
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? fallbackSize
        resolved.directURL = finalDirect
        resolved.md5Hash = sha256Hash
        resolved.refererURL = "https://send.now/\(fileCode)"
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - AkiraBox Resolver

    private func resolveAkiraBox(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        guard let url = URL(string: item.sourceURL) else {
            throw URLError(.badURL)
        }
        let pathParts = url.pathComponents.filter { $0 != "/" }
        let fileID: String
        if let fIdx = pathParts.firstIndex(of: "files"), fIdx + 1 < pathParts.count {
            fileID = pathParts[fIdx + 1]
        } else {
            fileID = pathParts.first ?? ""
        }
        guard !fileID.isEmpty else {
            throw NSError(domain: "AkiraBox", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid AkiraBox URL. Expected https://akirabox.to/<id>/file"
            ])
        }

        let canonicalPageURL = "https://akirabox.to/\(fileID)/file"
        await onProgress("Solving AkiraBox Turnstile verification…")
        let turnstileToken = try await WebKitSolver.shared.solveVikingTurnstile(
            pageURL: canonicalPageURL,
            sitekey: "0x4AAAAAAFCEoSHFCWK4n32K",
            action: "download"
        )

        await onProgress("Requesting signed storage URL from AkiraBox API…")
        let pageURLString = "https://akirabox.to/\(fileID)/file"
        var fileName = item.fileName
        var sizeBytes: Int64?
        var directURL: String?
        var apiError: String?

        if let pageURL = URL(string: pageURLString),
           let (pageData, _) = try? await performRequest(makeBrowserRequest(url: pageURL)),
           let html = String(data: pageData, encoding: .utf8) {
            if let ogTitle = firstMatch(pattern: #"<meta property="og:title" content="([^"]+)""#, in: html)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !ogTitle.isEmpty {
                fileName = htmlDecode(ogTitle)
            }
            if let szStr = firstMatch(pattern: #"\\"size\\":(\d+),\\"kind\\":\\"file\\""#, in: html),
               let sz = Int64(szStr), sz > 0 {
                sizeBytes = sz
            }
        }

        if let apiURL = URL(string: "https://akirabox.to/api/files/\(fileID)/download") {
            var postReq = makeBrowserRequest(url: apiURL, referer: pageURLString, origin: "https://akirabox.to")
            postReq.httpMethod = "POST"
            postReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            postReq.httpBody = try? JSONSerialization.data(withJSONObject: ["captcha": turnstileToken])
            if let (dlData, _) = try? await performRequest(postReq),
               let json = try? JSONSerialization.jsonObject(with: dlData) as? [String: Any] {
                if let err = json["error"] as? String, !err.isEmpty {
                    apiError = err
                }
                directURL = json["url"] as? String
            }
        }

        guard let finalDirect = directURL, !finalDirect.isEmpty else {
            throw NSError(domain: "AkiraBox", code: 500, userInfo: [
                NSLocalizedDescriptionKey: apiError ?? "AkiraBox did not return a signed download URL."
            ])
        }

        await onProgress("Probing AkiraBox storage node for byte-range support…")
        let probe = await probeDirectURLHeaders(urlString: finalDirect, referer: canonicalPageURL)
        let finalBytes = sizeBytes ?? probe.contentLength

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = finalBytes
        resolved.sizeText = finalBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        resolved.directURL = finalDirect
        resolved.refererURL = canonicalPageURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - KrakenFiles Resolver

    private func resolveKrakenFiles(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        await onProgress("Solving KrakenFiles Turnstile challenge…")
        let turnstileToken = try? await WebKitSolver.shared.solveVikingTurnstile(
            pageURL: cleanURL,
            sitekey: "0x4AAAAAAB4S-Cq-7quNHQy8"
        )

        await onProgress("Exchanging KrakenFiles token for krakencloud.net CDN link…")
        var fileName = item.fileName
        var fallbackSize = item.sizeText
        var directURL: String?

        if let pageURL = URL(string: cleanURL),
           let (pageData, _) = try? await performRequest(makeBrowserRequest(url: pageURL)),
           let html = String(data: pageData, encoding: .utf8) {
            if let name = firstMatch(pattern: #"<h5 class="file-name">([^<]+)</h5>"#, in: html)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                fileName = htmlDecode(name)
            }
            if let sz = firstMatch(pattern: #"<div class="lead-text">File size</div>\s*<div class="sub-text">([^<]+)</div>"#, in: html)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !sz.isEmpty {
                fallbackSize = sz
            }

            let dlToken = firstMatch(pattern: #"id="dl-token"[^>]*value="([^"]+)""#, in: html)
                ?? firstMatch(pattern: #"name="token"\s+value="([^"]+)""#, in: html)
                ?? ""
            let actionPath = firstMatch(pattern: #"id="dl-form"[^>]*action="([^"]+)""#, in: html)
                ?? firstMatch(pattern: #"action="(/download/[^"]+)""#, in: html)
                ?? ""

            if !actionPath.isEmpty, !dlToken.isEmpty,
               let actionURL = URL(string: "https://krakenfiles.com" + actionPath) {
                var postReq = makeBrowserRequest(url: actionURL, referer: cleanURL, origin: "https://krakenfiles.com")
                postReq.httpMethod = "POST"
                postReq.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
                postReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                postReq.setValue(actionURL.lastPathComponent, forHTTPHeaderField: "Hash")
                var formParts = ["token=\(dlToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? dlToken)"]
                if let tok = turnstileToken, !tok.isEmpty {
                    let encodedTok = tok.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? tok
                    formParts.append("cf-turnstile-response=\(encodedTok)")
                }
                postReq.httpBody = formParts.joined(separator: "&").data(using: .utf8)
                if let (dlData, _) = try? await performRequest(postReq),
                   let json = try? JSONSerialization.jsonObject(with: dlData) as? [String: Any],
                   let urlStr = json["url"] as? String, !urlStr.isEmpty {
                    directURL = urlStr
                }
            }

            if directURL == nil {
                directURL = firstMatch(pattern: #"<source\s+src="(https?://[^"]*krakencloud\.net/[^"]+)""#, in: html)
            }
        }

        if directURL == nil || directURL?.isEmpty == true {
            await onProgress("Bypassing KrakenFiles challenge in WebKit…")
            let wkResult = try await WebKitSolver.shared.solveQiwiOrMegaDBPage(pageURL: cleanURL, hostName: "KrakenFiles")
            directURL = wkResult.directURL
            if !wkResult.fileName.isEmpty {
                fileName = wkResult.fileName
            }
        }

        guard let finalDirect = directURL, !finalDirect.isEmpty else {
            throw NSError(domain: "KrakenFiles", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "KrakenFiles did not return a direct krakencloud.net URL."
            ])
        }

        await onProgress("Probing krakencloud.net CDN for byte-range & size…")
        let probe = await probeDirectURLHeaders(urlString: finalDirect, referer: cleanURL)

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? fallbackSize
        resolved.directURL = finalDirect
        resolved.refererURL = cleanURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - Qiwi Resolver

    private func resolveQiwi(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        guard let parsed = URL(string: cleanURL) else {
            throw URLError(.badURL)
        }

        // If already a direct spyderrock.com link
        if parsed.host?.lowercased().contains("spyderrock.com") == true {
            let probe = await probeDirectURLHeaders(urlString: cleanURL)
            var resolved = item
            resolved.fileName = probe.fileName ?? item.fileName
            resolved.sizeBytes = probe.contentLength
            resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
            resolved.directURL = cleanURL
            resolved.resumability = probe.acceptsRanges
                ? .resumable(maxThreads: 8)
                : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
            resolved.status = .resolved
            return [resolved]
        }

        await onProgress("Resolving Qiwi spyderrock.com direct link…")
        let result = try await WebKitSolver.shared.solveQiwiOrMegaDBPage(pageURL: cleanURL, hostName: "Qiwi")

        await onProgress("Probing spyderrock.com CDN for byte-range & size…")
        let probe = await probeDirectURLHeaders(urlString: result.directURL, referer: cleanURL)

        var resolved = item
        resolved.fileName = probe.fileName ?? result.fileName
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? result.sizeText
        resolved.directURL = result.directURL
        resolved.refererURL = cleanURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - MegaDB Resolver

    private func resolveMegaDB(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        await onProgress("Checking MegaDB download page…")

        var fileName = item.fileName
        var directURL: String?

        if let pageURL = URL(string: cleanURL),
           let (pageData, _) = try? await performRequest(makeBrowserRequest(url: pageURL)),
           let html = String(data: pageData, encoding: .utf8) {
            if let title = firstMatch(pattern: "<title>([^<]+)</title>", in: html)?
                .replacingOccurrences(of: " - MegaDB", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !title.isEmpty,
               !title.lowercased().contains("404") {
                fileName = htmlDecode(title)
            }
            directURL = firstMatch(pattern: #"href="(https?://[^"]*megadb\.net/[^"]*\?pt=[^"]+)""#, in: html)
        }

        if directURL == nil || directURL?.isEmpty == true {
            await onProgress("Solving MegaDB interactive challenge in WebKit…")
            let wkResult = try await WebKitSolver.shared.solveQiwiOrMegaDBPage(pageURL: cleanURL, hostName: "MegaDB")
            directURL = wkResult.directURL
            if !wkResult.fileName.isEmpty {
                fileName = wkResult.fileName
            }
        }

        guard let finalDirect = directURL, !finalDirect.isEmpty else {
            throw NSError(domain: "MegaDB", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "MegaDB did not return a direct download URL."
            ])
        }

        await onProgress("Probing MegaDB storage server for byte-range & size…")
        let probe = await probeDirectURLHeaders(urlString: finalDirect, referer: cleanURL)

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        resolved.directURL = finalDirect
        resolved.refererURL = cleanURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 4)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - Workupload Resolver

    private func resolveWorkupload(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        guard let parsed = URL(string: cleanURL) else {
            throw URLError(.badURL)
        }

        let pathParts = parsed.pathComponents.filter { $0 != "/" }
        let isArchive = pathParts.contains("archive")
        let fileID: String
        if let fIdx = pathParts.firstIndex(where: { $0 == "file" || $0 == "archive" }), fIdx + 1 < pathParts.count {
            fileID = pathParts[fIdx + 1]
        } else {
            fileID = pathParts.last ?? ""
        }

        guard !fileID.isEmpty else {
            throw NSError(domain: "Workupload", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid Workupload URL. Expected https://workupload.com/file/<id>"
            ])
        }

        await onProgress("Querying Workupload API…")
        var fileName = item.fileName
        var fallbackSize = item.sizeText
        var directURL: String?
        var needsWebKitFallback = false

        if let pageURL = URL(string: cleanURL),
           let (pageData, _) = try? await performRequest(makeBrowserRequest(url: pageURL)),
           let html = String(data: pageData, encoding: .utf8) {
            let lowerHTML = html.lowercased()
            if lowerHTML.contains("are you a human") || lowerHTML.contains("checking that you are not a robot") {
                needsWebKitFallback = true
            } else {
                if let title = firstMatch(pattern: "<title>(.*?)</title>", in: html)?
                    .replacingOccurrences(of: " - workupload", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !title.isEmpty,
                   !title.lowercased().contains("file not found") {
                    fileName = htmlDecode(title)
                }
                if let sz = firstMatch(pattern: #"class="[^"]*filesize[^"]*"[^>]*>(.*?)<"#, in: html)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !sz.isEmpty {
                    fallbackSize = sz
                }
            }
        }

        if !needsWebKitFallback {
            let endpoints = isArchive
                ? ["https://workupload.com/api/archive/getDownloadServer/\(fileID)", "https://workupload.com/api/file/getDownloadServer/\(fileID)"]
                : ["https://workupload.com/api/file/getDownloadServer/\(fileID)"]
            for endpoint in endpoints {
                if let apiURL = URL(string: endpoint),
                   let (dlData, dlResp) = try? await performRequest(makeBrowserRequest(url: apiURL, referer: cleanURL)),
                   (dlResp as? HTTPURLResponse)?.statusCode == 200,
                   let json = try? JSONSerialization.jsonObject(with: dlData) as? [String: Any],
                   (json["success"] as? Bool == true || (json["success"] as? Int) == 1),
                   let dataDict = json["data"] as? [String: Any],
                   let urlStr = dataDict["url"] as? String, !urlStr.isEmpty {
                    directURL = urlStr
                    break
                }
            }
        }

        if directURL == nil || directURL?.isEmpty == true {
            await onProgress("Clearing Workupload security check in WebKit…")
            let wkResult = try await WebKitSolver.shared.solveWorkuploadPage(
                pageURL: cleanURL,
                fileID: fileID,
                isArchive: isArchive
            )
            directURL = wkResult.directURL
            if !wkResult.fileName.isEmpty {
                fileName = htmlDecode(wkResult.fileName)
            }
            if !wkResult.sizeText.isEmpty {
                fallbackSize = wkResult.sizeText
            }
        }

        guard let finalDirect = directURL, !finalDirect.isEmpty else {
            throw NSError(domain: "Workupload", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "Workupload did not return a download server URL (file may be deleted or private)."
            ])
        }

        await onProgress("Probing Workupload CDN for byte-range & size…")
        let probe = await probeDirectURLHeaders(urlString: finalDirect, referer: cleanURL)

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? fallbackSize
        resolved.directURL = finalDirect
        resolved.refererURL = cleanURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - Internet Archive Resolver

    private func resolveInternetArchive(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        guard let url = URL(string: cleanURL) else {
            throw URLError(.badURL)
        }

        let pathParts = url.pathComponents.filter { $0 != "/" }
        guard !pathParts.isEmpty else {
            throw NSError(domain: "InternetArchive", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid Internet Archive URL."
            ])
        }

        var identifier = ""
        var targetFile: String?

        if let first = pathParts.first?.lowercased(),
           first == "details" || first == "download" || first == "stream" || first == "embed" {
            guard pathParts.count >= 2 else {
                throw NSError(domain: "InternetArchive", code: 400, userInfo: [
                    NSLocalizedDescriptionKey: "Internet Archive URL must contain an item identifier (e.g. archive.org/details/<id>)."
                ])
            }
            identifier = pathParts[1]
            if pathParts.count > 2, first != "stream" && first != "embed" {
                targetFile = pathParts[2...].joined(separator: "/")
            }
        } else if let itemsIdx = pathParts.firstIndex(of: "items"), itemsIdx + 1 < pathParts.count {
            identifier = pathParts[itemsIdx + 1]
            if itemsIdx + 2 < pathParts.count {
                targetFile = pathParts[(itemsIdx + 2)...].joined(separator: "/")
            }
        } else if pathParts.count == 1 {
            identifier = pathParts[0]
        }

        guard !identifier.isEmpty else {
            throw NSError(domain: "InternetArchive", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Could not parse Internet Archive item identifier from URL."
            ])
        }

        // Fast path: if URL already points directly to a specific file (/download/<id>/<file> or /items/<id>/<file>)
        if let target = targetFile, !target.isEmpty,
           pathParts.first?.lowercased() == "download" || pathParts.contains("items") {
            await onProgress("Probing Internet Archive CDN for byte-range & size…")
            let probe = await probeDirectURLHeaders(urlString: cleanURL)
            if probe.contentLength != nil || probe.fileName != nil {
                let decodedName = (URL(string: cleanURL)?.lastPathComponent.removingPercentEncoding)
                    ?? (target.removingPercentEncoding ?? target)
                var resolved = item
                resolved.fileName = probe.fileName ?? decodedName
                resolved.sizeBytes = probe.contentLength
                resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
                resolved.directURL = cleanURL
                resolved.refererURL = "https://archive.org/details/\(identifier)"
                resolved.resumability = probe.acceptsRanges
                    ? .resumable(maxThreads: 16)
                    : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
                resolved.status = .resolved
                return [resolved]
            }
        }

        await onProgress("Fetching Internet Archive metadata (\(identifier))…")
        guard let metaURL = URL(string: "https://archive.org/metadata/\(identifier)") else {
            throw URLError(.badURL)
        }

        var metaReq = URLRequest(url: metaURL)
        metaReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        metaReq.timeoutInterval = 30

        let (data, _) = try await performRequest(metaReq)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "InternetArchive", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Failed to parse Internet Archive metadata response."
            ])
        }

        if let err = json["error"] as? String {
            throw NSError(domain: "InternetArchive", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "Internet Archive error: \(err)"
            ])
        }

        if let isDark = json["is_dark"] as? Bool, isDark {
            throw NSError(domain: "InternetArchive", code: 403, userInfo: [
                NSLocalizedDescriptionKey: "This Internet Archive item has been marked dark or restricted."
            ])
        }

        let rawFiles = json["files"] as? [[String: Any]] ?? []

        // If a specific target file was requested in the URL:
        if let target = targetFile, !target.isEmpty {
            let decodedTarget = target.removingPercentEncoding ?? target
            let matched = rawFiles.first { f in
                guard let n = f["name"] as? String else { return false }
                return n.caseInsensitiveCompare(target) == .orderedSame ||
                       n.caseInsensitiveCompare(decodedTarget) == .orderedSame ||
                       (n.hasSuffix(target) || decodedTarget.hasSuffix(n))
            }

            let fileName = (matched?["name"] as? String) ?? (URL(string: cleanURL)?.lastPathComponent ?? target)
            let sizeBytes = (matched?["size"] as? NSNumber)?.int64Value
                ?? Int64((matched?["size"] as? String) ?? "0")
                ?? 0
            let md5 = matched?["md5"] as? String
            let encodedTarget = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
            let directURL = "https://archive.org/download/\(identifier)/\(encodedTarget)"

            await onProgress("Probing Internet Archive CDN for byte-range support…")
            let probe = await probeDirectURLHeaders(urlString: directURL)

            var resolved = item
            resolved.fileName = probe.fileName ?? fileName
            resolved.sizeBytes = probe.contentLength ?? (sizeBytes > 0 ? sizeBytes : nil)
            resolved.sizeText = resolved.sizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
            resolved.directURL = directURL
            resolved.refererURL = cleanURL
            resolved.md5Hash = md5
            resolved.resumability = .resumable(maxThreads: 16)
            resolved.status = .resolved
            return [resolved]
        }

        // Entire item / details page: filter out metadata, internal derivatives, and thumbnails
        var cleanFiles = rawFiles.filter { f in
            guard let name = f["name"] as? String, !name.isEmpty else { return false }
            let fmt = f["format"] as? String ?? ""
            if fmt == "Metadata" || fmt == "Archive BitTorrent" { return false }
            let lower = name.lowercased()
            if lower.hasSuffix(".xml") || lower.hasSuffix(".sqlite") || lower.hasSuffix(".torrent") { return false }
            if lower.hasSuffix("_thumb.jpg") || lower.hasSuffix("_thumb.png") || lower.contains("__ia_thumb") { return false }
            return true
        }

        if cleanFiles.isEmpty {
            cleanFiles = rawFiles.filter { f in
                let fmt = f["format"] as? String ?? ""
                return fmt != "Metadata"
            }
        }

        guard !cleanFiles.isEmpty else {
            throw NSError(domain: "InternetArchive", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "No downloadable files found in Internet Archive item '\(identifier)'."
            ])
        }

        // Sort candidate files by size descending so primary payload files appear first
        cleanFiles.sort { a, b in
            let sa = (a["size"] as? NSNumber)?.int64Value ?? Int64((a["size"] as? String) ?? "0") ?? 0
            let sb = (b["size"] as? NSNumber)?.int64Value ?? Int64((b["size"] as? String) ?? "0") ?? 0
            return sa > sb
        }

        var results: [ResolvedFileItem] = []
        for (idx, f) in cleanFiles.enumerated() {
            guard let name = f["name"] as? String, !name.isEmpty else { continue }
            let sizeBytes = (f["size"] as? NSNumber)?.int64Value
                ?? Int64((f["size"] as? String) ?? "0")
                ?? 0
            let md5 = f["md5"] as? String
            let encodedName = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
            let direct = "https://archive.org/download/\(identifier)/\(encodedName)"

            let entry = ResolvedFileItem(
                id: idx == 0 ? item.id : UUID(),
                sourceURL: "https://archive.org/download/\(identifier)/\(encodedName)",
                host: .internetArchive,
                fileName: name,
                sizeText: sizeBytes > 0 ? ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) : "—",
                sizeBytes: sizeBytes > 0 ? sizeBytes : nil,
                directURL: direct,
                md5Hash: md5,
                refererURL: cleanURL,
                resumability: .resumable(maxThreads: 16),
                status: .resolved,
                addedAt: item.addedAt
            )
            results.append(entry)
        }

        return results
    }

    // MARK: - Catbox Resolver

    private func resolveCatbox(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        guard var comps = URLComponents(string: cleanURL) else { throw URLError(.badURL) }

        if comps.host?.lowercased() == "catbox.moe" {
            comps.host = "files.catbox.moe"
        }
        guard let directURL = comps.string else { throw URLError(.badURL) }

        await onProgress("Probing Catbox CDN for byte-range & size…")
        return [await buildProbedItem(item: item, directURL: directURL, referer: nil, maxThreads: 8)]
    }

    // MARK: - Dropbox Resolver

    private func resolveDropbox(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        guard var comps = URLComponents(string: cleanURL) else { throw URLError(.badURL) }

        var queryItems = (comps.queryItems ?? []).filter { $0.name != "dl" && $0.name != "raw" }
        queryItems.append(URLQueryItem(name: "dl", value: "1"))
        comps.queryItems = queryItems

        guard let directURL = comps.string else { throw URLError(.badURL) }

        await onProgress("Probing Dropbox CDN for direct link & size…")
        return [await buildProbedItem(item: item, directURL: directURL, referer: cleanURL, maxThreads: 8)]
    }

    // MARK: - GitHub Resolver

    private func resolveGitHub(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        guard let url = URL(string: cleanURL) else { throw URLError(.badURL) }
        let parts = url.pathComponents.filter { $0 != "/" }

        // Handle github.com/<owner>/<repo>/releases/tag/<tag> or /releases/latest
        if url.host?.lowercased().contains("github.com") == true,
           parts.count >= 4,
           parts[2] == "releases",
           (parts[3] == "latest" || (parts[3] == "tag" && parts.count >= 5)) {
            let owner = parts[0]
            let repo = parts[1]
            let apiPath = parts[3] == "latest"
                ? "https://api.github.com/repos/\(owner)/\(repo)/releases/latest"
                : "https://api.github.com/repos/\(owner)/\(repo)/releases/tags/\(parts[4])"

            await onProgress("Fetching GitHub release assets…")
            if let apiURL = URL(string: apiPath) {
                var req = URLRequest(url: apiURL)
                req.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                if let (data, _) = try? await performRequest(req),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let assets = json["assets"] as? [[String: Any]], !assets.isEmpty {
                    var results: [ResolvedFileItem] = []
                    for (idx, asset) in assets.enumerated() {
                        guard let name = asset["name"] as? String,
                              let dlURL = asset["browser_download_url"] as? String else { continue }
                        let sizeBytes = (asset["size"] as? NSNumber)?.int64Value ?? 0
                        results.append(ResolvedFileItem(
                            id: idx == 0 ? item.id : UUID(),
                            sourceURL: dlURL,
                            host: .github,
                            fileName: name,
                            sizeText: sizeBytes > 0 ? ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) : "—",
                            sizeBytes: sizeBytes > 0 ? sizeBytes : nil,
                            directURL: dlURL,
                            refererURL: cleanURL,
                            resumability: .resumable(maxThreads: 8),
                            status: .resolved,
                            addedAt: item.addedAt
                        ))
                    }
                    if !results.isEmpty { return results }
                }
            }
        }

        // Rewrite github.com/<owner>/<repo>/blob/<branch>/<path> -> raw.githubusercontent.com
        var directURL = cleanURL
        if url.host?.lowercased().contains("github.com") == true,
           parts.count >= 5,
           parts[2] == "blob" {
            let owner = parts[0]
            let repo = parts[1]
            let rest = parts[3...].joined(separator: "/")
            directURL = "https://raw.githubusercontent.com/\(owner)/\(repo)/\(rest)"
        }

        await onProgress("Probing GitHub CDN for byte-range & size…")
        return [await buildProbedItem(item: item, directURL: directURL, referer: nil, maxThreads: 8)]
    }

    // MARK: - Hugging Face Resolver

    private func resolveHuggingFace(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        var directURL = cleanURL
            .replacingOccurrences(of: "https://hf.co/", with: "https://huggingface.co/")
            .replacingOccurrences(of: "http://hf.co/", with: "https://huggingface.co/")

        // Convert /blob/ web viewer URLs to /resolve/ download URLs
        if directURL.contains("/blob/") {
            directURL = directURL.replacingOccurrences(of: "/blob/", with: "/resolve/")
        }

        await onProgress("Probing Hugging Face CDN for byte-range & size…")
        return [await buildProbedItem(item: item, directURL: directURL, referer: cleanURL, maxThreads: 16)]
    }

    private func buildProbedItem(
        item: ResolvedFileItem,
        directURL: String,
        referer: String?,
        maxThreads: Int
    ) async -> ResolvedFileItem {
        let probe = await probeDirectURLHeaders(urlString: directURL, referer: referer)
        var resolved = item
        resolved.fileName = probe.fileName ?? ResolvedFileItem.inferFilename(from: directURL)
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? item.sizeText
        resolved.directURL = directURL
        resolved.refererURL = referer
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: maxThreads)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return resolved
    }

    // MARK: - FilesYard Resolver

    private func resolveFilesYard(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        guard let pageURL = URL(string: cleanURL) else { throw URLError(.badURL) }

        await onProgress("Loading FilesYard page…")
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieAcceptPolicy = .always
        cfg.httpShouldSetCookies = true
        cfg.httpCookieStorage = HTTPCookieStorage()
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        var getReq = URLRequest(url: pageURL)
        getReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        getReq.timeoutInterval = 15

        let (htmlData, _) = try await session.data(for: getReq)
        let html = String(data: htmlData, encoding: .utf8) ?? ""

        guard let fileID = firstMatch(pattern: #"data-file-id="([^"]+)""#, in: html), !fileID.isEmpty else {
            throw NSError(domain: "FilesYard", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "Could not locate file metadata on FilesYard page (file may be deleted)."
            ])
        }
        let statID = firstMatch(pattern: #"data-stat-id="([^"]+)""#, in: html) ?? ""
        let fileLink = firstMatch(pattern: #"data-file-link="([^"]+)""#, in: html) ?? pageURL.lastPathComponent
        let fileName = firstMatch(pattern: #"data-file-name="([^"]+)""#, in: html).map { htmlDecode($0) } ?? item.fileName
        let csrfToken = firstMatch(pattern: #"name="csrf-token"\s+content="([^"]+)""#, in: html)
        let captchaRequired = firstMatch(pattern: #"window\.captchaRequired\s*=\s*(true|false)"#, in: html) == "true"
        let sitekey = firstMatch(pattern: #"data-sitekey="([^"]+)""#, in: html)
        let countdown = Int(firstMatch(pattern: #"window\.countdownSeconds\s*=\s*(\d+)"#, in: html) ?? "5") ?? 5

        var turnstileToken: String?
        if captchaRequired, let sk = sitekey, !sk.isEmpty {
            await onProgress("Solving FilesYard Turnstile challenge…")
            turnstileToken = try await WebKitSolver.shared.solveVikingTurnstile(pageURL: cleanURL, sitekey: sk)
        }

        if countdown > 0 {
            await onProgress("Waiting \(countdown)s FilesYard countdown…")
            try await Task.sleep(nanoseconds: UInt64(countdown) * 1_000_000_000 + 600_000_000)
        }

        await onProgress("Requesting signed FilesYard download URL…")
        guard let apiURL = URL(string: "https://filesyard.com/downloading") else { throw URLError(.badURL) }
        var body: [String: Any] = [
            "u_id": fileID,
            "s_id": statID,
            "file_link": fileLink,
            "ab": 0
        ]
        if let tok = turnstileToken {
            body["cf-turnstile-response"] = tok
        }

        var postReq = URLRequest(url: apiURL)
        postReq.httpMethod = "POST"
        postReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        postReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        postReq.setValue("application/json", forHTTPHeaderField: "Accept")
        postReq.setValue(cleanURL, forHTTPHeaderField: "Referer")
        postReq.setValue("https://filesyard.com", forHTTPHeaderField: "Origin")
        if let csrf = csrfToken, !csrf.isEmpty {
            postReq.setValue(csrf, forHTTPHeaderField: "X-CSRF-TOKEN")
        }
        postReq.httpBody = try JSONSerialization.data(withJSONObject: body)
        postReq.timeoutInterval = 15

        let (respData, _) = try await session.data(for: postReq)
        guard let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
              let directURL = json["download_url"] as? String, !directURL.isEmpty else {
            let errMsg = (try? JSONSerialization.jsonObject(with: respData) as? [String: Any])?["message"] as? String
                ?? "FilesYard did not return a signed download URL."
            throw NSError(domain: "FilesYard", code: 500, userInfo: [NSLocalizedDescriptionKey: errMsg])
        }

        await onProgress("Probing FilesYard CDN for byte-range & size…")
        let probe = await probeDirectURLHeaders(urlString: directURL, referer: cleanURL)

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? item.sizeText
        resolved.directURL = directURL
        resolved.refererURL = cleanURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - Mocha Resolver

    private func resolveMocha(
        item: ResolvedFileItem,
        password: String?,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        guard let parsed = URL(string: cleanURL) else { throw URLError(.badURL) }
        let parts = parsed.pathComponents.filter { $0 != "/" }
        let shareToken: String
        if let sIdx = parts.firstIndex(of: "share"), sIdx + 1 < parts.count {
            shareToken = parts[sIdx + 1]
        } else {
            shareToken = parts.last ?? ""
        }
        guard !shareToken.isEmpty else {
            throw NSError(domain: "Mocha", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid Mocha share URL. Expected https://mocha.my/share/<token>"
            ])
        }

        await onProgress("Fetching Mocha share metadata…")
        guard let metaURL = URL(string: "https://mocha.my/api/shares/\(shareToken)") else { throw URLError(.badURL) }
        var metaReq = URLRequest(url: metaURL)
        metaReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        let (metaData, _) = try await performRequest(metaReq)
        guard let metaJSON = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any] else {
            throw NSError(domain: "Mocha", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Failed to parse Mocha metadata response."
            ])
        }
        if let err = metaJSON["error"] as? String {
            throw NSError(domain: "Mocha", code: 404, userInfo: [NSLocalizedDescriptionKey: "Mocha: \(err)"])
        }
        let shareObj = (metaJSON["share"] as? [String: Any]) ?? (metaJSON["publicShare"] as? [String: Any]) ?? [:]
        let fileName = (shareObj["originalName"] as? String) ?? item.fileName
        let fileSize = (shareObj["fileSize"] as? NSNumber)?.int64Value
        let passwordProtected = shareObj["passwordProtected"] as? Bool ?? false

        var accessToken: String?
        if passwordProtected {
            guard let pwd = password, !pwd.isEmpty else {
                throw NSError(domain: "Mocha", code: 401, userInfo: [
                    NSLocalizedDescriptionKey: "This Mocha share is password-protected. Enter the password above and retry."
                ])
            }
            guard let pwURL = URL(string: "https://mocha.my/api/shares/\(shareToken)/verify-password") else { throw URLError(.badURL) }
            var pwReq = URLRequest(url: pwURL)
            pwReq.httpMethod = "POST"
            pwReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            pwReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
            pwReq.httpBody = try JSONSerialization.data(withJSONObject: ["password": pwd])
            let (pwData, _) = try await performRequest(pwReq)
            if let pwJSON = try? JSONSerialization.jsonObject(with: pwData) as? [String: Any],
               let tok = pwJSON["accessToken"] as? String {
                accessToken = tok
            } else {
                throw NSError(domain: "Mocha", code: 403, userInfo: [
                    NSLocalizedDescriptionKey: "Incorrect Mocha share password."
                ])
            }
        }

        await onProgress("Verifying Mocha Turnstile challenge…")
        let sharePageURL = "https://mocha.my/share/\(shareToken)"
        let turnstileToken = try await WebKitSolver.shared.solveVikingTurnstile(
            pageURL: sharePageURL,
            sitekey: "0x4AAAAAADvCUptk-JVN3aZp"
        )

        await onProgress("Exchanging Mocha verification ticket…")
        guard let verifyURL = URL(string: "https://mocha.my/api/turnstile/verify") else { throw URLError(.badURL) }
        var verifyReq = URLRequest(url: verifyURL)
        verifyReq.httpMethod = "POST"
        verifyReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        verifyReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        verifyReq.setValue(sharePageURL, forHTTPHeaderField: "Referer")
        verifyReq.setValue("https://mocha.my", forHTTPHeaderField: "Origin")
        verifyReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "token": turnstileToken,
            "shareToken": shareToken
        ])

        let (verifyData, _) = try await performRequest(verifyReq)
        guard let verifyJSON = try? JSONSerialization.jsonObject(with: verifyData) as? [String: Any],
              verifyJSON["success"] as? Bool == true,
              let ticket = verifyJSON["ticket"] as? String, !ticket.isEmpty else {
            throw NSError(domain: "Mocha", code: 403, userInfo: [
                NSLocalizedDescriptionKey: "Mocha Turnstile verification failed."
            ])
        }

        var dlStr = "https://mocha.my/api/shares/\(shareToken)/download?format=json&ticket=\(ticket.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ticket)"
        if let at = accessToken {
            dlStr += "&accessToken=\(at.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? at)"
        }
        guard let dlAPI = URL(string: dlStr) else { throw URLError(.badURL) }
        var dlReq = URLRequest(url: dlAPI)
        dlReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        dlReq.setValue(sharePageURL, forHTTPHeaderField: "Referer")

        let (dlData, _) = try await performRequest(dlReq)
        guard let dlJSON = try? JSONSerialization.jsonObject(with: dlData) as? [String: Any],
              let directURL = dlJSON["url"] as? String, !directURL.isEmpty else {
            let errMsg = (try? JSONSerialization.jsonObject(with: dlData) as? [String: Any])?["error"] as? String
                ?? "Mocha did not return a direct download URL."
            throw NSError(domain: "Mocha", code: 500, userInfo: [NSLocalizedDescriptionKey: errMsg])
        }

        await onProgress("Probing Mocha CDN for byte-range & size…")
        let probe = await probeDirectURLHeaders(urlString: directURL, referer: sharePageURL)
        let finalBytes = probe.contentLength ?? fileSize

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = finalBytes
        resolved.sizeText = finalBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        resolved.directURL = directURL
        resolved.refererURL = sharePageURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - FileKeeper Resolver

    private func resolveFileKeeper(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        guard let pageURL = URL(string: cleanURL) else { throw URLError(.badURL) }
        let parts = pageURL.pathComponents.filter { $0 != "/" }
        guard let first = parts.first, !first.isEmpty, first.lowercased() != "download" else {
            throw NSError(domain: "FileKeeper", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid FileKeeper URL — please paste a specific file link (e.g. https://filekeeper.net/<file_id>)."
            ])
        }

        await onProgress("Loading FileKeeper page…")
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieAcceptPolicy = .always
        cfg.httpShouldSetCookies = true
        cfg.httpCookieStorage = HTTPCookieStorage()
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        var req1 = URLRequest(url: pageURL)
        req1.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        req1.timeoutInterval = 15

        let (data1, _) = try await session.data(for: req1)
        var html = String(data: data1, encoding: .utf8) ?? ""

        // Step 1: XFS download1 -> download2
        if let op = firstMatch(pattern: #"name=["']op["']\s+value=["']([^"']+)["']"#, in: html), op == "download1" {
            let idVal = firstMatch(pattern: #"name=["']id["']\s+value=["']([^"']+)["']"#, in: html) ?? first
            let fnameVal = firstMatch(pattern: #"name=["']fname["']\s+value=["']([^"']+)["']"#, in: html) ?? ""
            let usrLogin = firstMatch(pattern: #"name=["']usr_login["']\s+value=["']([^"']*)["']"#, in: html) ?? ""

            var form = URLComponents()
            form.queryItems = [
                URLQueryItem(name: "op", value: "download1"),
                URLQueryItem(name: "usr_login", value: usrLogin),
                URLQueryItem(name: "id", value: idVal),
                URLQueryItem(name: "fname", value: fnameVal),
                URLQueryItem(name: "referer", value: ""),
                URLQueryItem(name: "method_free", value: "Free Download")
            ]

            await onProgress("Submitting FileKeeper free download form…")
            var post1 = URLRequest(url: pageURL)
            post1.httpMethod = "POST"
            post1.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
            post1.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            post1.setValue(cleanURL, forHTTPHeaderField: "Referer")
            post1.httpBody = form.percentEncodedQuery?.data(using: .utf8)
            let (data2, _) = try await session.data(for: post1)
            html = String(data: data2, encoding: .utf8) ?? html
        }

        // Step 2: Check for countdown & submit download2
        var directURL: String?
        if let randVal = firstMatch(pattern: #"name=["']rand["']\s+value=["']([^"']+)["']"#, in: html), !randVal.isEmpty {
            let idVal = firstMatch(pattern: #"name=["']id["']\s+value=["']([^"']+)["']"#, in: html) ?? first
            if let cdStr = firstMatch(pattern: #"(?:countdown|seconds)[^0-9]{0,20}(\d{1,2})"#, in: html),
               let secs = Int(cdStr), secs > 0, secs <= 30 {
                await onProgress("Waiting \(secs)s FileKeeper countdown…")
                try await Task.sleep(nanoseconds: UInt64(secs) * 1_000_000_000 + 500_000_000)
            }

            var form2 = URLComponents()
            form2.queryItems = [
                URLQueryItem(name: "op", value: "download2"),
                URLQueryItem(name: "id", value: idVal),
                URLQueryItem(name: "rand", value: randVal),
                URLQueryItem(name: "referer", value: cleanURL),
                URLQueryItem(name: "method_free", value: "Free Download"),
                URLQueryItem(name: "method_premium", value: "")
            ]

            await onProgress("Extracting FileKeeper direct stream link…")
            var post2 = URLRequest(url: pageURL)
            post2.httpMethod = "POST"
            post2.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
            post2.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            post2.setValue(cleanURL, forHTTPHeaderField: "Referer")
            post2.httpBody = form2.percentEncodedQuery?.data(using: .utf8)

            let (data3, resp3) = try await session.data(for: post2)
            if let http3 = resp3 as? HTTPURLResponse,
               let loc = http3.value(forHTTPHeaderField: "Location"), loc.hasPrefix("http") {
                directURL = loc
            } else {
                let html3 = String(data: data3, encoding: .utf8) ?? ""
                directURL = firstMatch(pattern: #"href=["'](https?://[^"']+/d/[^"']+)["']"#, in: html3)
                    ?? firstMatch(pattern: #"href=["'](https?://[^"']*filekeeper[^"']*\.(?:zip|rar|7z|mkv|mp4|iso|bin|exe|dmg|pdf)[^"']*)["']"#, in: html3)
            }
        }

        guard let finalDirect = directURL, !finalDirect.isEmpty else {
            throw NSError(domain: "FileKeeper", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "Could not extract direct download link from FileKeeper."
            ])
        }

        await onProgress("Probing FileKeeper CDN for byte-range & size…")
        return [await buildProbedItem(item: item, directURL: finalDirect, referer: cleanURL, maxThreads: 4)]
    }

    // MARK: - Probe Direct URL Headers (Accept-Ranges & Content-Length)

    private func probeDirectURLHeaders(urlString: String, referer: String? = nil) async -> (acceptsRanges: Bool, contentLength: Int64?, fileName: String?) {
        guard let url = URL(string: urlString) else {
            return (true, nil, nil)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        if let ref = referer {
            req.setValue(ref, forHTTPHeaderField: "Referer")
        }
        req.timeoutInterval = 8

        var acceptRanges = false
        var contentLen: Int64?
        var dispositionFilename: String?

        if let (_, resp) = try? await performRequest(req),
           let http = resp as? HTTPURLResponse {
            acceptRanges = (http.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased().contains("bytes")
            if let clStr = http.value(forHTTPHeaderField: "Content-Length"), let cl = Int64(clStr), cl > 0 {
                contentLen = cl
            } else if http.expectedContentLength > 0 {
                contentLen = http.expectedContentLength
            }
            dispositionFilename = extractDispositionFilename(from: http)
        }

        // Many CDNs (e.g. Buzzheavier ts.buzzheavier.com, FuckingFast dl.fuckingfast.co) omit Content-Length / Accept-Ranges on HEAD,
        // but return 206 Partial Content + Content-Range: bytes 0-0/TOTAL on a 1-byte Range GET.
        if !acceptRanges || contentLen == nil {
            var rangeReq = URLRequest(url: url)
            rangeReq.httpMethod = "GET"
            rangeReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
            rangeReq.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            if let ref = referer {
                rangeReq.setValue(ref, forHTTPHeaderField: "Referer")
            }
            rangeReq.timeoutInterval = 8

            if let ( bytes, resp) = try? await directSession.bytes(for: rangeReq),
               let http = resp as? HTTPURLResponse {
                bytes.task.cancel()
                if http.statusCode == 206 || (http.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased().contains("bytes") {
                    acceptRanges = true
                }
                if let cr = http.value(forHTTPHeaderField: "Content-Range"),
                   let totalStr = firstMatch(pattern: #"/([0-9]+)\s*$"#, in: cr),
                   let total = Int64(totalStr), total > 0 {
                    contentLen = total
                } else if contentLen == nil, let clStr = http.value(forHTTPHeaderField: "Content-Length"), let cl = Int64(clStr), cl > 1 {
                    contentLen = cl
                }
                if dispositionFilename == nil {
                    dispositionFilename = extractDispositionFilename(from: http)
                }
            }
        }

        return (acceptRanges, contentLen, dispositionFilename)
    }

    private func extractDispositionFilename(from http: HTTPURLResponse) -> String? {
        guard let cd = http.value(forHTTPHeaderField: "Content-Disposition") else { return nil }
        if let utf8Fn = firstMatch(pattern: #"filename\*=UTF-8''([^;]+)"#, in: cd) {
            let trimmed = utf8Fn.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            return trimmed.removingPercentEncoding ?? trimmed
        }
        if let fn = firstMatch(pattern: #"filename=["']?([^"';]+)["']?"#, in: cd) {
            let trimmed = fn.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            return trimmed.removingPercentEncoding ?? trimmed
        }
        return nil
    }

    // MARK: - MEGA Resolver

    private func resolveMega(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        guard let parsed = Self.parseMegaURL(item.sourceURL) else {
            throw NSError(domain: "MEGA", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid MEGA URL. Expected https://mega.nz/file/<id>#<key> or /folder/<id>#<key>."
            ])
        }

        if parsed.isFolder {
            return try await resolveMegaFolder(
                folderID: parsed.id,
                folderKeyB64: parsed.key,
                targetFileID: parsed.subFileID,
                sourceItem: item,
                onProgress: onProgress
            )
        } else {
            return [try await resolveMegaFile(
                fileID: parsed.id,
                fileKeyB64: parsed.key,
                folderID: nil,
                sourceItem: item,
                onProgress: onProgress
            )]
        }
    }

    private struct ParsedMegaURL {
        let isFolder: Bool
        let id: String
        let key: String
        let subFileID: String?
    }

    private static func parseMegaURL(_ raw: String) -> ParsedMegaURL? {
        // Modern format: https://mega.nz/file/<id>#<key> or /folder/<id>#<key>[/file/<subId>]
        // Legacy format: https://mega.nz/#!<id>!<key> or /#F!<id>!<key>
        guard let url = URL(string: raw) else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        let frag = url.fragment ?? ""

        if parts.count >= 2 && (parts[0] == "file" || parts[0] == "folder") && !frag.isEmpty {
            let isFolder = (parts[0] == "folder")
            let id = parts[1]
            let fragParts = frag.components(separatedBy: "/file/")
            let key = fragParts[0]
            let subFile = fragParts.count > 1 ? fragParts[1] : nil
            guard !id.isEmpty && !key.isEmpty else { return nil }
            return ParsedMegaURL(isFolder: isFolder, id: id, key: key, subFileID: subFile)
        }

        if frag.hasPrefix("!") || frag.hasPrefix("F!") {
            let comps = frag.components(separatedBy: "!")
            if frag.hasPrefix("F!"), comps.count >= 3 {
                return ParsedMegaURL(isFolder: true, id: comps[1], key: comps[2], subFileID: comps.count > 3 ? comps[3] : nil)
            } else if comps.count >= 3 {
                return ParsedMegaURL(isFolder: false, id: comps[1], key: comps[2], subFileID: nil)
            }
        }
        return nil
    }

    private func resolveMegaFile(
        fileID: String,
        fileKeyB64: String,
        folderID: String?,
        sourceItem: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> ResolvedFileItem {
        await onProgress("Querying MEGA API for file metadata & CDN node…")
        let keyData = Self.megaBase64Decode(fileKeyB64)
        guard keyData.count >= 32 else {
            throw NSError(domain: "MEGA", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid MEGA decryption key."
            ])
        }
        var aesKey = Data(count: 16)
        for i in 0..<16 {
            aesKey[i] = keyData[i] ^ keyData[i + 16]
        }

        var apiURLStr = "https://g.api.mega.co.nz/cs?id=0"
        if let fid = folderID { apiURLStr += "&n=\(fid)" }
        let payload: [[String: Any]] = folderID != nil
            ? [["a": "g", "g": 1, "n": fileID]]
            : [["a": "g", "g": 1, "p": fileID]]

        var req = URLRequest(url: URL(string: apiURLStr)!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, _) = try await performRequest(req)

        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [Any], let first = arr.first else {
            throw NSError(domain: "MEGA", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Unexpected response from MEGA API."
            ])
        }
        if let errCode = first as? Int {
            throw NSError(domain: "MEGA", code: errCode, userInfo: [
                NSLocalizedDescriptionKey: Self.megaErrorMessage(errCode)
            ])
        }
        guard let dict = first as? [String: Any],
              let directURL = dict["g"] as? String, !directURL.isEmpty else {
            throw NSError(domain: "MEGA", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "MEGA did not return a download URL (quota or removed file)."
            ])
        }

        let sizeBytes = (dict["s"] as? NSNumber)?.int64Value
        let atB64 = dict["at"] as? String ?? ""
        let fileName = Self.megaDecryptAttributes(atB64, key: aesKey) ?? sourceItem.fileName
        let sizeText = sizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"

        var resolved = sourceItem
        resolved.fileName = fileName
        resolved.sizeBytes = sizeBytes
        resolved.sizeText = sizeText
        resolved.directURL = directURL
        resolved.megaKey = fileKeyB64
        resolved.resumability = .resumable(maxThreads: 1)
        resolved.status = .resolved
        return resolved
    }

    private func resolveMegaFolder(
        folderID: String,
        folderKeyB64: String,
        targetFileID: String?,
        sourceItem: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        await onProgress("Fetching MEGA folder contents…")
        let folderKey = Self.megaBase64Decode(folderKeyB64)
        guard folderKey.count >= 16 else {
            throw NSError(domain: "MEGA", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid MEGA folder decryption key."
            ])
        }
        let masterKey = Data(folderKey.prefix(16))

        var req = URLRequest(url: URL(string: "https://g.api.mega.co.nz/cs?id=0&n=\(folderID)")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [["a": "f", "c": 1, "r": 1]])
        let (data, _) = try await performRequest(req)

        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [Any], let first = arr.first else {
            throw NSError(domain: "MEGA", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Unexpected response from MEGA folder API."
            ])
        }
        if let errCode = first as? Int {
            throw NSError(domain: "MEGA", code: errCode, userInfo: [
                NSLocalizedDescriptionKey: Self.megaErrorMessage(errCode)
            ])
        }
        guard let dict = first as? [String: Any],
              let nodes = dict["f"] as? [[String: Any]] else {
            throw NSError(domain: "MEGA", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "No files found in MEGA folder."
            ])
        }

        let fileNodes = nodes.filter { ($0["t"] as? Int) == 0 }
        let filteredNodes: [[String: Any]] = if let tid = targetFileID, !tid.isEmpty {
            fileNodes.filter { ($0["h"] as? String) == tid }
        } else {
            fileNodes
        }

        var results: [ResolvedFileItem] = []
        for (idx, node) in filteredNodes.enumerated() {
            guard let nodeHandle = node["h"] as? String,
                  let kField = node["k"] as? String,
                  let encKeyB64 = kField.components(separatedBy: ":").last else { continue }
            let encKeyData = Self.megaBase64Decode(encKeyB64)
            guard let decNodeKey = Self.megaDecryptAESECB(encKeyData, key: masterKey), decNodeKey.count >= 32 else {
                continue
            }
            let nodeKeyB64 = Self.megaBase64Encode(decNodeKey)
            let isFirst = (idx == 0)
            let baseItem = isFirst ? sourceItem : ResolvedFileItem(sourceURL: "https://mega.nz/folder/\(folderID)#\(folderKeyB64)/file/\(nodeHandle)", host: .mega)
            await onProgress("Resolving MEGA file \(idx + 1) of \(filteredNodes.count)…")
            if let resolved = try? await resolveMegaFile(
                fileID: nodeHandle,
                fileKeyB64: nodeKeyB64,
                folderID: folderID,
                sourceItem: baseItem,
                onProgress: onProgress
            ) {
                results.append(resolved)
            }
        }

        guard !results.isEmpty else {
            throw NSError(domain: "MEGA", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "No downloadable files found in MEGA folder."
            ])
        }
        return results
    }

    private static func megaBase64Decode(_ input: String) -> Data {
        var b64 = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: ",", with: "")
        while b64.count % 4 != 0 { b64.append("=") }
        return Data(base64Encoded: b64) ?? Data()
    }

    private static func megaBase64Encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func megaDecryptAESECB(_ data: Data, key: Data) -> Data? {
        guard data.count % 16 == 0, key.count == 16 else { return nil }
        var out = Data(count: data.count)
        var outLen = 0
        let status = out.withUnsafeMutableBytes { outBuf in
            data.withUnsafeBytes { inBuf in
                key.withUnsafeBytes { keyBuf in
                    CCCrypt(
                        CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionECBMode),
                        keyBuf.baseAddress, kCCKeySizeAES128,
                        nil,
                        inBuf.baseAddress, data.count,
                        outBuf.baseAddress, data.count,
                        &outLen
                    )
                }
            }
        }
        return status == kCCSuccess ? out.prefix(outLen) : nil
    }

    private static func megaDecryptAttributes(_ atB64: String, key: Data) -> String? {
        let enc = megaBase64Decode(atB64)
        guard !enc.isEmpty, enc.count % 16 == 0, key.count == 16 else { return nil }
        var out = Data(count: enc.count)
        var outLen = 0
        let status = out.withUnsafeMutableBytes { outBuf in
            enc.withUnsafeBytes { inBuf in
                key.withUnsafeBytes { keyBuf in
                    CCCrypt(
                        CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(0),
                        keyBuf.baseAddress, kCCKeySizeAES128,
                        nil,
                        inBuf.baseAddress, enc.count,
                        outBuf.baseAddress, enc.count,
                        &outLen
                    )
                }
            }
        }
        guard status == kCCSuccess,
              let rawStr = String(data: out.prefix(outLen), encoding: .utf8) else { return nil }
        let trimmed = rawStr.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        guard trimmed.hasPrefix("MEGA") else { return nil }
        let jsonStr = String(trimmed.dropFirst(4))
        guard let jsonData = jsonStr.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let name = obj["n"] as? String, !name.isEmpty else {
            return nil
        }
        return name
    }

    private static func megaErrorMessage(_ code: Int) -> String {
        switch code {
        case -2: return "MEGA invalid argument."
        case -9: return "MEGA file or folder no longer exists."
        case -11: return "MEGA access denied."
        case -16: return "MEGA link blocked or removed."
        case -17: return "MEGA transfer quota exceeded."
        case -18: return "MEGA file temporarily unavailable."
        default: return "MEGA API error (\(code))."
        }
    }

    // MARK: - UploadHaven Resolver

    private func resolveUploadHaven(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        let cleanURL = item.sourceURL.components(separatedBy: "#").first ?? item.sourceURL
        guard let pageURL = URL(string: cleanURL) else { throw URLError(.badURL) }

        await onProgress("Fetching UploadHaven page & session tokens…")
        let uhConfig = URLSessionConfiguration.ephemeral
        uhConfig.httpCookieAcceptPolicy = .always
        uhConfig.httpShouldSetCookies = true
        let redirectDelegate = NoRedirectDelegate()
        let uhSession = URLSession(configuration: uhConfig, delegate: redirectDelegate, delegateQueue: nil)
        defer { uhSession.invalidateAndCancel() }

        var getReq = URLRequest(url: pageURL)
        getReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        getReq.setValue("https://uploadhaven.com/", forHTTPHeaderField: "Referer")
        let (htmlData, _) = try await uhSession.data(for: getReq)
        let html = String(data: htmlData, encoding: .utf8) ?? ""

        if html.contains("Hotlink protection active") {
            throw NSError(domain: "UploadHaven", code: 403, userInfo: [
                NSLocalizedDescriptionKey: "UploadHaven hotlink protection rejected the request."
            ])
        }

        let token = firstMatch(pattern: #"name="_token"[^>]*value="([^"]+)""#, in: html)
            ?? firstMatch(pattern: #"value="([^"]+)"[^>]*name="_token""#, in: html)
        let key = firstMatch(pattern: #"name="key"[^>]*value="([^"]+)""#, in: html) ?? ""
        let time = firstMatch(pattern: #"name="time"[^>]*value="([^"]+)""#, in: html) ?? ""
        let hash = firstMatch(pattern: #"name="hash"[^>]*value="([^"]+)""#, in: html) ?? ""
        let claim = firstMatch(pattern: #"name="claim"[^>]*value="([^"]+)""#, in: html)

        guard let formToken = token, !formToken.isEmpty, !key.isEmpty, !hash.isEmpty else {
            throw NSError(domain: "UploadHaven", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "UploadHaven file not found or form tokens missing."
            ])
        }

        let fileNameRaw = firstMatch(pattern: #"<div class="uh-dl-fname">([^<]+)</div>"#, in: html)
        let sizeRaw = firstMatch(pattern: #"<div class="uh-dl-fsize">([^<]+)</div>"#, in: html)
        let fileName = fileNameRaw.map { htmlDecode($0) } ?? item.fileName
        let fallbackSize = sizeRaw.map { htmlDecode($0) } ?? item.sizeText

        let secondsStr = firstMatch(pattern: #"let\s+seconds\s*=\s*(\d+)\s*;"#, in: html) ?? "15"
        let waitSeconds = Double(Int(secondsStr) ?? 15)
        let sitekey = firstMatch(pattern: #"data-sitekey="([^"]+)""#, in: html) ?? "0x4AAAAAAEOwKWvRziUZN0oV"
        let startTime = Date()

        await onProgress("Solving UploadHaven Turnstile challenge…")
        let turnstileToken = try await WebKitSolver.shared.solveVikingTurnstile(
            pageURL: cleanURL,
            sitekey: sitekey
        )

        let remaining = waitSeconds + 0.5 - Date().timeIntervalSince(startTime)
        if remaining > 0 {
            await onProgress("Waiting \(Int(ceil(remaining)))s for UploadHaven countdown…")
            try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
        }

        await onProgress("Submitting UploadHaven download form…")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        var pairs: [(String, String)] = [
            ("_token", formToken),
            ("key", key),
            ("time", time),
            ("hash", hash),
            ("type", "free"),
            ("cf-turnstile-response", turnstileToken)
        ]
        if let claim, !claim.isEmpty {
            pairs.append(("claim", claim))
        }
        let bodyStr = pairs.map { k, v in
            let ek = k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k
            let ev = v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
            return "\(ek)=\(ev)"
        }.joined(separator: "&")

        var postReq = URLRequest(url: pageURL)
        postReq.httpMethod = "POST"
        postReq.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        postReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        postReq.setValue("https://uploadhaven.com", forHTTPHeaderField: "Origin")
        postReq.setValue(cleanURL, forHTTPHeaderField: "Referer")
        postReq.httpBody = bodyStr.data(using: .utf8)

        let (postData, postResp) = try await uhSession.data(for: postReq)
        var directURL: String?

        if let http = postResp as? HTTPURLResponse,
           (300...399).contains(http.statusCode),
           let location = http.value(forHTTPHeaderField: "Location"), !location.isEmpty {
            directURL = URL(string: location, relativeTo: pageURL)?.absoluteString ?? location
        } else {
            let postHTML = String(data: postData, encoding: .utf8) ?? ""
            if let href = firstMatch(pattern: #"<a[^>]*href="(https?://[^"]+)"[^>]*>(?:[^<]*click here|[^<]*Download)"#, in: postHTML) {
                directURL = htmlDecode(href)
            } else if let href = firstMatch(pattern: #"href="(https?://[^"/]+\.uploadhaven\.com/[^"]+)""#, in: postHTML) {
                directURL = htmlDecode(href)
            } else if let loc = firstMatch(pattern: #"window\.location(?:\.href)?\s*=\s*['"](https?://[^'"]+)['"]"#, in: postHTML) {
                directURL = htmlDecode(loc)
            } else if let errMsg = firstMatch(pattern: #"<div class="alert alert-danger[^"]*">([\s\S]*?)</div>"#, in: postHTML) {
                let stripped = errMsg.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                let cleaned = htmlDecode(stripped).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                if !cleaned.isEmpty {
                    throw NSError(domain: "UploadHaven", code: 403, userInfo: [
                        NSLocalizedDescriptionKey: cleaned
                    ])
                }
            }
        }

        guard let finalDirect = directURL, !finalDirect.isEmpty else {
            throw NSError(domain: "UploadHaven", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "UploadHaven did not return a direct download URL."
            ])
        }

        await onProgress("Verifying UploadHaven CDN byte-range & size headers…")
        let probe = await probeDirectURLHeaders(urlString: finalDirect, referer: cleanURL)

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? fallbackSize
        resolved.directURL = finalDirect
        resolved.refererURL = cleanURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 4)
            : .singleStreamOnly(reason: "UploadHaven server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - Networking & Parsing Helpers

    private func performRequest(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await directSession.data(for: request)
        } catch {
            return try await URLSession.shared.data(for: request)
        }
    }

    private var regexCache: [String: NSRegularExpression] = [:]

    private func firstMatch(pattern: String, in text: String) -> String? {
        let regex: NSRegularExpression
        if let cached = regexCache[pattern] {
            regex = cached
        } else if let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
            regexCache[pattern] = compiled
            regex = compiled
        } else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let groupRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[groupRange])
    }

    private static let htmlEntityRegex = try? NSRegularExpression(pattern: #"&#(x?[0-9a-fA-F]+);"#)

    private func htmlDecode(_ string: String) -> String {
        var result = string
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
        if let regex = Self.htmlEntityRegex {
            let matches = regex.matches(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result))
            for m in matches.reversed() {
                guard let fullRange = Range(m.range, in: result),
                      let codeRange = Range(m.range(at: 1), in: result) else { continue }
                let codeStr = String(result[codeRange])
                let scalarVal: UInt32? = codeStr.hasPrefix("x")
                    ? UInt32(codeStr.dropFirst(), radix: 16)
                    : UInt32(codeStr, radix: 10)
                if let val = scalarVal, let scalar = UnicodeScalar(val) {
                    result.replaceSubrange(fullRange, with: String(scalar))
                }
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - JDownloader .dlc Container Decryption

    func decryptDLC(fileURL: URL) async throws -> [String] {
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer { if accessed { fileURL.stopAccessingSecurityScopedResource() } }

        let data = try Data(contentsOf: fileURL)
        guard let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            throw NSError(domain: "DLCParser", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Could not read .dlc file as text."
            ])
        }
        return try await decryptDLC(content: raw)
    }

    func decryptDLC(content rawContent: String) async throws -> [String] {
        let trimmed = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(domain: "DLCParser", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "The .dlc file is empty."
            ])
        }

        // Fast path: unencrypted XML or plain URL list inside the container
        if trimmed.contains("<url>") || trimmed.contains("http://") || trimmed.contains("https://") {
            let directLinks = extractPlainURLs(from: trimmed)
            if !directLinks.isEmpty {
                return directLinks
            }
        }

        // Standard encrypted JDownloader DLC container: decrypt via dcrypt.it
        guard let apiURL = URL(string: "https://dcrypt.it/decrypt/paste") else {
            throw URLError(.badURL)
        }

        var formAllowed = CharacterSet.alphanumerics
        formAllowed.insert(charactersIn: "-._~")
        let encodedBody = "content=" + (trimmed.addingPercentEncoding(withAllowedCharacters: formAllowed) ?? trimmed)

        var req = URLRequest(url: apiURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue(chromeUA, forHTTPHeaderField: "User-Agent")
        req.httpBody = encodedBody.data(using: .utf8)
        req.timeoutInterval = 20

        let (respData, _) = try await performRequest(req)
        guard let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any] else {
            throw NSError(domain: "DLCParser", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Invalid response from DLC decryption service."
            ])
        }

        if let formErrors = json["form_errors"] as? [String: Any],
           let contentErrs = formErrors["content"] as? [String],
           let firstErr = contentErrs.first {
            throw NSError(domain: "DLCParser", code: 422, userInfo: [
                NSLocalizedDescriptionKey: "Invalid .dlc file: \(firstErr)"
            ])
        }

        if let err = json["error"] as? String {
            throw NSError(domain: "DLCParser", code: 422, userInfo: [
                NSLocalizedDescriptionKey: err
            ])
        }

        var links: [String] = []
        if let success = json["success"] as? [String: Any] {
            if let arr = success["links"] as? [String] {
                links = arr
            } else if let dict = success["links"] as? [String: Any] {
                links = dict.values.compactMap { $0 as? String }
            }
        }

        let cleaned = Array(NSOrderedSet(array: links.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
            $0.hasPrefix("http://") || $0.hasPrefix("https://")
        })) as? [String] ?? []

        guard !cleaned.isEmpty else {
            throw NSError(domain: "DLCParser", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "No download links found inside .dlc container."
            ])
        }
        return cleaned
    }

    private func extractPlainURLs(from text: String) -> [String] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var urls: [String] = []
        var seen = Set<String>()
        for match in detector.matches(in: text, options: [], range: range) {
            if let u = match.url?.absoluteString, (u.hasPrefix("http://") || u.hasPrefix("https://")), !seen.contains(u) {
                seen.insert(u)
                urls.append(u)
            }
        }
        return urls
    }

    // MARK: - DropDrive PoW Solver

    private static func solveDropDrivePoW(seed: String, count: Int, difficulty: Int) async -> [Int] {
        await Task.detached(priority: .userInitiated) {
            var nonces = [Int](repeating: 0, count: count)
            let fullBytes = difficulty / 8
            let remainingBits = difficulty % 8
            let mask: UInt8 = remainingBits > 0 ? UInt8((0xFF << (8 - remainingBits)) & 0xFF) : 0

            for i in 0..<count {
                var nonce = 0
                while true {
                    let input = Data("\(seed):\(i):\(nonce)".utf8)
                    let digest = SHA256.hash(data: input)
                    var valid = true
                    var idx = 0
                    for byte in digest {
                        if idx < fullBytes {
                            if byte != 0 {
                                valid = false
                                break
                            }
                        } else if idx == fullBytes && remainingBits > 0 {
                            if (byte & mask) != 0 {
                                valid = false
                            }
                            break
                        } else {
                            break
                        }
                        idx += 1
                    }
                    if valid {
                        nonces[i] = nonce
                        break
                    }
                    nonce += 1
                }
            }
            return nonces
        }.value
    }

    // MARK: - Pillowcase Resolver

    private func resolvePillowcase(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        guard let url = URL(string: item.sourceURL) else {
            throw URLError(.badURL)
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard let fileID = parts.last, !fileID.isEmpty, fileID != "f" else {
            throw NSError(domain: "Pillowcase", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid Pillowcase URL. Expected https://pillows.su/f/<id>"
            ])
        }

        let canonicalPageURL = "https://pillows.su/f/\(fileID)"
        let downloadURL = "https://api.pillows.su/api/download/\(fileID)"
        let fallbackGetURL = "https://api.pillows.su/api/get/\(fileID)"

        await onProgress("Probing Pillowcase CDN for file metadata…")
        var directURL = downloadURL
        var probe = await probeDirectURLHeaders(urlString: directURL, referer: canonicalPageURL)
        if probe.contentLength == nil && probe.fileName == nil {
            let getProbe = await probeDirectURLHeaders(urlString: fallbackGetURL, referer: canonicalPageURL)
            if getProbe.contentLength != nil || getProbe.fileName != nil {
                directURL = fallbackGetURL
                probe = getProbe
            }
        }

        var pageTitle: String?
        if probe.fileName == nil || probe.contentLength == nil {
            if let pageURL = URL(string: canonicalPageURL),
               let (pageData, pageResp) = try? await performRequest(makeBrowserRequest(url: pageURL)) {
                if let http = pageResp as? HTTPURLResponse, http.statusCode == 404 {
                    throw NSError(domain: "Pillowcase", code: 404, userInfo: [
                        NSLocalizedDescriptionKey: "Pillowcase file not found (404)."
                    ])
                }
                if let html = String(data: pageData, encoding: .utf8) {
                    if let ogTitle = firstMatch(pattern: #"<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']"#, in: html) {
                        pageTitle = htmlDecode(ogTitle)
                    } else if let rawTitle = firstMatch(pattern: #"<title>([^<]+)</title>"#, in: html) {
                        let decoded = htmlDecode(rawTitle)
                        if !decoded.lowercased().contains("not found") && decoded.lowercased() != "pillowcase" {
                            pageTitle = decoded
                                .replacingOccurrences(of: " | Pillowcase", with: "")
                                .replacingOccurrences(of: " - Pillowcase", with: "")
                        }
                    }
                }
            }
        }

        guard probe.fileName != nil || probe.contentLength != nil || pageTitle != nil else {
            throw NSError(domain: "Pillowcase", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "Could not resolve Pillowcase file '\(fileID)'."
            ])
        }

        var resolved = item
        resolved.fileName = probe.fileName ?? pageTitle ?? "\(fileID).mp3"
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        resolved.directURL = directURL
        resolved.refererURL = canonicalPageURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - Mixdrop Resolver

    private func resolveMixdrop(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        guard let url = URL(string: item.sourceURL), let host = url.host else {
            throw URLError(.badURL)
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        var fileID = ""
        if let idx = parts.firstIndex(where: { $0 == "f" || $0 == "e" }), idx + 1 < parts.count {
            fileID = parts[idx + 1]
        } else if let first = parts.first {
            fileID = first
        }
        guard !fileID.isEmpty else {
            throw NSError(domain: "Mixdrop", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid Mixdrop URL. Expected /f/<id> or /e/<id>."
            ])
        }

        let embedURLString = "https://\(host)/e/\(fileID)"
        guard let embedURL = URL(string: embedURLString) else {
            throw URLError(.badURL)
        }

        await onProgress("Fetching Mixdrop embed page…")
        let (data, resp) = try await performRequest(makeBrowserRequest(url: embedURL, referer: "https://\(host)/"))
        let finalEmbedURL = resp.url?.absoluteString ?? embedURLString
        guard let html = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "Mixdrop", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Failed to decode Mixdrop response."
            ])
        }

        let unpacked = Self.unpackDeanEdwardsScripts(in: html)
        let searchCorpus = unpacked.isEmpty ? html : "\(html)\n\(unpacked)"

        let rawStream = firstMatch(pattern: #"MDCore\.wurl\s*=\s*["']([^"']+)["']"#, in: searchCorpus)
            ?? firstMatch(pattern: #"wurl\s*=\s*["']([^"']+)["']"#, in: searchCorpus)
            ?? firstMatch(pattern: #"["'](//[^"']+\.mp4[^"']*)["']"#, in: searchCorpus)

        guard var directURL = rawStream, !directURL.isEmpty else {
            throw NSError(domain: "Mixdrop", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "Could not extract Mixdrop video stream URL."
            ])
        }
        if directURL.hasPrefix("//") {
            directURL = "https:" + directURL
        }

        var fileName = item.fileName
        if let rawTitle = firstMatch(pattern: #"<title>([^<]+)</title>"#, in: html) {
            let cleaned = htmlDecode(rawTitle)
                .replacingOccurrences(of: " - MixDrop", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: " | MixDrop", with: "", options: .caseInsensitive)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty && !cleaned.lowercased().hasPrefix("mixdrop") {
                fileName = cleaned.lowercased().hasSuffix(".mp4") ? cleaned : "\(cleaned).mp4"
            }
        }

        await onProgress("Probing Mixdrop CDN byte-range support…")
        let probe = await probeDirectURLHeaders(urlString: directURL, referer: finalEmbedURL)
        if let probedName = probe.fileName, !probedName.isEmpty {
            fileName = probedName
        } else if fileName == item.fileName || fileName.isEmpty {
            fileName = "\(fileID).mp4"
        }

        var resolved = item
        resolved.fileName = fileName
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        resolved.directURL = directURL
        resolved.refererURL = finalEmbedURL
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - Streamable Resolver

    private func resolveStreamable(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        guard let url = URL(string: item.sourceURL) else {
            throw URLError(.badURL)
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        let shortcode: String
        if let first = parts.first, ["e", "o", "s"].contains(first), parts.count > 1 {
            shortcode = parts[1]
        } else {
            shortcode = parts.last ?? ""
        }
        guard !shortcode.isEmpty else {
            throw NSError(domain: "Streamable", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid Streamable URL. Expected https://streamable.com/<id>"
            ])
        }

        let apiURLString = "https://api.streamable.com/videos/\(shortcode)"
        guard let apiURL = URL(string: apiURLString) else {
            throw URLError(.badURL)
        }

        await onProgress("Fetching Streamable video metadata…")
        let (data, _) = try await performRequest(makeBrowserRequest(url: apiURL, referer: "https://streamable.com/\(shortcode)"))
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw NSError(domain: "Streamable", code: 404, userInfo: [
                NSLocalizedDescriptionKey: text.isEmpty ? "Unexpected response from Streamable API." : text
            ])
        }

        if let files = json["files"] as? [String: Any] {
            var chosenURL: String?
            var chosenSize: Int64?

            if let mp4 = files["mp4"] as? [String: Any], let u = mp4["url"] as? String, !u.isEmpty {
                chosenURL = u
                if let sz = mp4["size"] as? NSNumber { chosenSize = sz.int64Value }
            } else if let mobile = files["mp4-mobile"] as? [String: Any], let u = mobile["url"] as? String, !u.isEmpty {
                chosenURL = u
                if let sz = mobile["size"] as? NSNumber { chosenSize = sz.int64Value }
            } else {
                for (_, val) in files {
                    if let dict = val as? [String: Any], let u = dict["url"] as? String, !u.isEmpty {
                        chosenURL = u
                        if let sz = dict["size"] as? NSNumber { chosenSize = sz.int64Value }
                        break
                    }
                }
            }

            guard var directURL = chosenURL else {
                throw NSError(domain: "Streamable", code: 404, userInfo: [
                    NSLocalizedDescriptionKey: "No downloadable MP4 stream found for Streamable video '\(shortcode)'."
                ])
            }
            if directURL.hasPrefix("//") {
                directURL = "https:" + directURL
            }

            var fileName = "\(shortcode).mp4"
            if let title = json["title"] as? String {
                let cleaned = title
                    .replacingOccurrences(of: "/", with: "-")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    fileName = cleaned.lowercased().hasSuffix(".mp4") ? cleaned : "\(cleaned).mp4"
                }
            }

            let referer = "https://streamable.com/\(shortcode)"
            await onProgress("Probing Streamable CDN byte-range support…")
            let probe = await probeDirectURLHeaders(urlString: directURL, referer: referer)
            let finalBytes = chosenSize ?? probe.contentLength

            var resolved = item
            resolved.fileName = fileName
            resolved.sizeBytes = finalBytes
            resolved.sizeText = finalBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
            resolved.directURL = directURL
            resolved.refererURL = referer
            resolved.resumability = probe.acceptsRanges
                ? .resumable(maxThreads: 8)
                : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
            resolved.status = .resolved
            return [resolved]
        }

        throw NSError(domain: "Streamable", code: 404, userInfo: [
            NSLocalizedDescriptionKey: "Streamable video '\(shortcode)' has no playable files."
        ])
    }

    // MARK: - DoodStream Resolver

    private func resolveDoodStream(
        item: ResolvedFileItem,
        onProgress: @MainActor @Sendable (String) -> Void
    ) async throws -> [ResolvedFileItem] {
        guard let url = URL(string: item.sourceURL), let host = url.host else {
            throw URLError(.badURL)
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        var videoID = ""
        if let idx = parts.firstIndex(where: { $0 == "d" || $0 == "e" }), idx + 1 < parts.count {
            videoID = parts[idx + 1]
        } else if let last = parts.last {
            videoID = last
        }
        guard !videoID.isEmpty else {
            throw NSError(domain: "DoodStream", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid DoodStream URL. Expected /d/<id> or /e/<id>."
            ])
        }

        let initialEmbedString = "https://\(host)/e/\(videoID)"
        guard let initialEmbedURL = URL(string: initialEmbedString) else {
            throw URLError(.badURL)
        }

        await onProgress("Fetching DoodStream embed page…")
        let (data, resp) = try await performRequest(makeBrowserRequest(url: initialEmbedURL, referer: "https://\(host)/"))
        let finalEmbedURL = resp.url ?? initialEmbedURL
        let finalEmbedString = finalEmbedURL.absoluteString
        let baseDomain: String
        if let scheme = finalEmbedURL.scheme, let finalHost = finalEmbedURL.host {
            baseDomain = "\(scheme)://\(finalHost)"
        } else {
            baseDomain = "https://\(host)"
        }

        guard let html = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "DoodStream", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Failed to decode DoodStream page."
            ])
        }

        guard let passPathSuffix = firstMatch(pattern: #"(/pass_md5/[^'"\s]+)"#, in: html) else {
            throw NSError(domain: "DoodStream", code: 403, userInfo: [
                NSLocalizedDescriptionKey: "DoodStream pass_md5 endpoint not found (file may be deleted or protected by Cloudflare)."
            ])
        }

        guard let passURL = URL(string: "\(baseDomain)\(passPathSuffix)") else {
            throw URLError(.badURL)
        }

        await onProgress("Requesting DoodStream CDN token…")
        let (passData, _) = try await performRequest(makeBrowserRequest(url: passURL, referer: finalEmbedString))
        let baseStreamURL = String(data: passData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard baseStreamURL.hasPrefix("http") else {
            throw NSError(domain: "DoodStream", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "DoodStream pass_md5 returned an invalid stream base URL."
            ])
        }

        let randomSuffix = Self.randomAlphanumeric(length: 10)
        let tokenParam = firstMatch(pattern: #"\?token=([^&'"\s]+)"#, in: html) ?? randomSuffix
        let expiryMs = Int64(Date().timeIntervalSince1970 * 1000)
        let directURL = "\(baseStreamURL)\(randomSuffix)?token=\(tokenParam)&expiry=\(expiryMs)"

        var fileName = "\(videoID).mp4"
        if let rawTitle = firstMatch(pattern: #"<title>([^<]+)</title>"#, in: html) {
            let cleaned = htmlDecode(rawTitle)
                .replacingOccurrences(of: " - DoodStream", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: " - Watch ", with: "", options: .caseInsensitive)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty && !cleaned.lowercased().hasPrefix("doodstream") {
                fileName = cleaned.lowercased().hasSuffix(".mp4") ? cleaned : "\(cleaned).mp4"
            }
        }

        await onProgress("Probing DoodStream CDN byte-range support…")
        let probe = await probeDirectURLHeaders(urlString: directURL, referer: finalEmbedString)

        var resolved = item
        resolved.fileName = probe.fileName ?? fileName
        resolved.sizeBytes = probe.contentLength
        resolved.sizeText = probe.contentLength.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        resolved.directURL = directURL
        resolved.refererURL = finalEmbedString
        resolved.resumability = probe.acceptsRanges
            ? .resumable(maxThreads: 8)
            : .singleStreamOnly(reason: "Server did not advertise Accept-Ranges: bytes.")
        resolved.status = .resolved
        return [resolved]
    }

    // MARK: - Packed JS & Token Helpers

    private static let packedJSRegex = try? NSRegularExpression(
        pattern: #"eval\(function\(p,a,c,k,e,[dr]\)\{.*?\}\('((?:\\.|[^'\\])*)',(\d+),(\d+),'((?:\\.|[^'\\])*)'\.split\('\|'\)"#,
        options: [.dotMatchesLineSeparators]
    )

    private static let wordTokenRegex = try? NSRegularExpression(pattern: #"\b([0-9A-Za-z]+)\b"#)

    private static func unpackDeanEdwardsScripts(in html: String) -> String {
        guard let packedRegex = packedJSRegex, let wordRegex = wordTokenRegex else { return "" }
        let fullRange = NSRange(html.startIndex..<html.endIndex, in: html)
        let matches = packedRegex.matches(in: html, options: [], range: fullRange)
        var unpackedParts: [String] = []

        for match in matches {
            guard match.numberOfRanges >= 5,
                  let pRange = Range(match.range(at: 1), in: html),
                  let aRange = Range(match.range(at: 2), in: html),
                  let kRange = Range(match.range(at: 4), in: html),
                  let radix = Int(html[aRange]) else { continue }

            let payload = String(html[pRange])
                .replacingOccurrences(of: "\\'", with: "'")
                .replacingOccurrences(of: "\\\\", with: "\\")
            let words = String(html[kRange]).components(separatedBy: "|")

            var result = ""
            var lastEnd = payload.startIndex
            let pNSRange = NSRange(payload.startIndex..<payload.endIndex, in: payload)
            for wordMatch in wordRegex.matches(in: payload, options: [], range: pNSRange) {
                guard let tokenRange = Range(wordMatch.range(at: 1), in: payload) else { continue }
                result.append(contentsOf: payload[lastEnd..<tokenRange.lowerBound])
                let token = String(payload[tokenRange])
                if let idx = decodeBase(token, radix: radix), idx < words.count, !words[idx].isEmpty {
                    result.append(words[idx])
                } else {
                    result.append(token)
                }
                lastEnd = tokenRange.upperBound
            }
            result.append(contentsOf: payload[lastEnd..<payload.endIndex])
            unpackedParts.append(result)
        }
        return unpackedParts.joined(separator: "\n")
    }

    private static func decodeBase(_ str: String, radix: Int) -> Int? {
        guard radix >= 2 && radix <= 62 else { return nil }
        var value = 0
        for scalar in str.unicodeScalars {
            let digit: Int
            switch scalar.value {
            case 48...57: digit = Int(scalar.value - 48)           // 0-9
            case 97...122: digit = Int(scalar.value - 97) + 10     // a-z
            case 65...90: digit = Int(scalar.value - 65) + 36      // A-Z
            default: return nil
            }
            if digit >= radix { return nil }
            value = value * radix + digit
        }
        return value
    }

    private static func randomAlphanumeric(length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<length).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
