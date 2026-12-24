import DownloadsCore
import CommonCrypto
import Foundation

struct Aria2TaskStatus: Sendable {
    let gid: String
    let status: String // "active", "waiting", "paused", "error", "complete", "removed"
    let completedLength: Int64
    let totalLength: Int64
    let downloadSpeed: Int64
    let connections: Int
    let errorMessage: String?
    let localPath: String?
}

actor Aria2DownloadManager {
    static let shared = Aria2DownloadManager()

    private var daemonProcess: Process?
    private let rpcPort = 16899
    private var rpcURL: URL {
        URL(string: "http://127.0.0.1:\(rpcPort)/jsonrpc")!
    }

    private lazy var rpcSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = 5
        return URLSession(configuration: cfg)
    }()

    var aria2BinaryPath: String? {
        let candidates = [
            "/opt/homebrew/bin/aria2c",
            "/usr/local/bin/aria2c",
            "/usr/bin/aria2c"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    func ensureDaemonRunning() async throws {
        if let proc = daemonProcess, proc.isRunning {
            return
        }
        // Check if an existing aria2c RPC server is already listening on rpcPort
        if (try? await callRPC(method: "aria2.getVersion", params: [])) != nil {
            return
        }

        guard let bin = aria2BinaryPath else {
            throw NSError(domain: "Aria2", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "aria2c binary not found at /opt/homebrew/bin/aria2c."
            ])
        }

        let savedConcurrent = UserDefaults.standard.integer(forKey: "maxConcurrentDownloads")
        let maxConcurrent = (1...10).contains(savedConcurrent) ? savedConcurrent : 5
        let savedLimitMB = UserDefaults.standard.integer(forKey: "speedLimitMBs")
        let speedLimitArg = savedLimitMB > 0 ? "\(savedLimitMB)M" : "0"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.arguments = [
            "--enable-rpc=true",
            "--rpc-listen-all=false",
            "--rpc-listen-port=\(rpcPort)",
            "--async-dns=false",
            "--file-allocation=none",
            "--continue=true",
            "--auto-file-renaming=false",
            "--allow-overwrite=true",
            "--max-concurrent-downloads=\(maxConcurrent)",
            "--max-overall-download-limit=\(speedLimitArg)",
            "--quiet=true"
        ]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        self.daemonProcess = proc
        Self.activeDaemonPID = proc.processIdentifier

        // Wait up to 2 seconds for RPC server to accept connections
        for _ in 1...10 {
            try await Task.sleep(nanoseconds: 200_000_000)
            if (try? await callRPC(method: "aria2.getVersion", params: [])) != nil {
                return
            }
        }
    }

    func startDownload(
        for item: ResolvedFileItem,
        mirrors: [ResolvedFileItem] = [],
        directory: URL
    ) async throws -> String {
        if let megaKey = item.megaKey, !megaKey.isEmpty {
            return try await startMegaDownload(for: item, megaKey: megaKey, directory: directory)
        }

        try await ensureDaemonRunning()

        let targetURL = directory.appendingPathComponent(item.fileName)
        let controlURL = directory.appendingPathComponent(item.fileName + ".aria2")
        await removeConflictingTasks(forPath: targetURL.path)

        let fileExists = FileManager.default.fileExists(atPath: targetURL.path)
        let controlExists = FileManager.default.fileExists(atPath: controlURL.path)

        // Only enable continue=true when resuming with an existing .aria2 control file or starting fresh.
        // If a leftover file exists without a .aria2 control file, allow overwrite with continue=false so aria2c never aborts.
        let shouldContinue = (fileExists && !controlExists) ? false : item.resumability.isResumable
        let allowOverwrite = !controlExists

        let uris = Self.poolableURIs(primary: item, mirrors: mirrors)
        let threads = item.effectiveThreads
        let totalSplits = uris.count > 1 ? min(max(uris.count * threads, 2), 16) : threads
        var options: [String: Any] = [
            "dir": directory.path,
            "out": item.fileName,
            "max-connection-per-server": "\(threads)",
            "split": "\(totalSplits)",
            "min-split-size": uris.count > 1 ? "1M" : "4M",
            "continue": shouldContinue ? "true" : "false",
            "allow-overwrite": allowOverwrite ? "true" : "false",
            "auto-file-renaming": "false",
            "file-allocation": "none",
            "user-agent": item.customHeaders?["User-Agent"] ?? "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36"
        ]
        if uris.count > 1 {
            options["uri-selector"] = "adaptive"
        }

        var headers: [String] = []
        if let token = item.cookieToken, !token.isEmpty {
            headers.append("Cookie: accountToken=\(token)")
        } else if let cookieHeader = item.cookieHeader, !cookieHeader.isEmpty {
            headers.append("Cookie: \(cookieHeader)")
        }
        if let customHeaders = item.customHeaders {
            for (key, value) in customHeaders where key.caseInsensitiveCompare("User-Agent") != .orderedSame && key.caseInsensitiveCompare("Referer") != .orderedSame && key.caseInsensitiveCompare("Cookie") != .orderedSame {
                headers.append("\(key): \(value)")
            }
        }
        if !headers.isEmpty {
            options["header"] = headers
        }
        if let ref = item.refererURL, !ref.isEmpty {
            options["referer"] = ref
        }

        let result = try await callRPC(method: "aria2.addUri", params: [uris, options])
        guard let gid = result as? String else {
            throw NSError(domain: "Aria2", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Failed to start aria2c download task."
            ])
        }
        return gid
    }

    nonisolated static func poolableURIs(primary: ResolvedFileItem, mirrors: [ResolvedFileItem]) -> [String] {
        var uris = [primary.directURL]
        guard primary.resumability.isResumable, primary.megaKey == nil else {
            return uris
        }

        var seen = Set(uris)
        for m in mirrors {
            guard m.id != primary.id,
                  m.status.isResolved,
                  !m.directURL.isEmpty,
                  m.megaKey == nil,
                  m.resumability.isResumable else { continue }

            if let ps = primary.sizeBytes, let ms = m.sizeBytes, ps > 0, ms > 0, abs(ps - ms) > 1024 {
                continue
            }
            // aria2.addUri shares one header/referer set across URIs in a task.
            if m.cookieToken != primary.cookieToken { continue }
            if m.cookieHeader != primary.cookieHeader { continue }
            if let mRef = m.refererURL, !mRef.isEmpty, mRef != primary.refererURL { continue }

            if seen.insert(m.directURL).inserted {
                uris.append(m.directURL)
            }
        }
        return uris
    }

    private func removeConflictingTasks(forPath targetPath: String) async {
        let queries: [(String, [Any])] = [
            ("aria2.tellActive", [["gid", "files"]]),
            ("aria2.tellWaiting", [0, 100, ["gid", "files"]]),
            ("aria2.tellStopped", [0, 100, ["gid", "files"]])
        ]
        for (method, params) in queries {
            guard let list = try? await callRPC(method: method, params: params) as? [[String: Any]] else { continue }
            for entry in list {
                guard let gid = entry["gid"] as? String,
                      let files = entry["files"] as? [[String: Any]] else { continue }
                let matches = files.contains { ($0["path"] as? String) == targetPath }
                if matches {
                    _ = try? await callRPC(method: "aria2.forceRemove", params: [gid])
                    _ = try? await callRPC(method: "aria2.removeDownloadResult", params: [gid])
                }
            }
        }
    }

    func pauseDownload(gid: String) async throws {
        if gid.hasPrefix("mega-") {
            pauseMegaDownload(gid: gid)
            return
        }
        _ = try await callRPC(method: "aria2.pause", params: [gid])
    }

    func resumeDownload(gid: String) async throws {
        if gid.hasPrefix("mega-") {
            try await resumeMegaDownload(gid: gid)
            return
        }
        _ = try await callRPC(method: "aria2.unpause", params: [gid])
    }

    func cancelDownload(gid: String) async {
        if gid.hasPrefix("mega-") {
            cancelMegaDownload(gid: gid)
            return
        }
        _ = try? await callRPC(method: "aria2.forceRemove", params: [gid])
        _ = try? await callRPC(method: "aria2.removeDownloadResult", params: [gid])
    }

    func applyGlobalOptions(maxConcurrent: Int, speedLimitMBs: Int) async {
        let clamped = min(max(maxConcurrent, 1), 10)
        let limitStr = speedLimitMBs > 0 ? "\(speedLimitMBs)M" : "0"
        _ = try? await callRPC(method: "aria2.changeGlobalOption", params: [[
            "max-concurrent-downloads": "\(clamped)",
            "max-overall-download-limit": limitStr
        ]])
    }

    func queryStatus(gid: String) async throws -> Aria2TaskStatus {
        if gid.hasPrefix("mega-") {
            return queryMegaStatus(gid: gid)
        }
        let keys = ["gid", "status", "completedLength", "totalLength", "downloadSpeed", "connections", "errorMessage", "files"]
        let res = try await callRPC(method: "aria2.tellStatus", params: [gid, keys])
        guard let dict = res as? [String: Any] else {
            throw NSError(domain: "Aria2", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Invalid status response from aria2c."
            ])
        }

        let status = dict["status"] as? String ?? "unknown"
        let completed = Int64(dict["completedLength"] as? String ?? "0") ?? 0
        let total = Int64(dict["totalLength"] as? String ?? "0") ?? 0
        let speed = Int64(dict["downloadSpeed"] as? String ?? "0") ?? 0
        let conns = Int(dict["connections"] as? String ?? "0") ?? 0
        let errMsg = dict["errorMessage"] as? String

        var filePath: String?
        if let files = dict["files"] as? [[String: Any]], let first = files.first {
            filePath = first["path"] as? String
        }

        return Aria2TaskStatus(
            gid: gid,
            status: status,
            completedLength: completed,
            totalLength: total,
            downloadSpeed: speed,
            connections: conns,
            errorMessage: errMsg,
            localPath: filePath
        )
    }

    private nonisolated(unsafe) static var activeDaemonPID: Int32 = 0

    nonisolated func shutdownDaemonSync() {
        let pid = Self.activeDaemonPID
        if pid > 0 {
            kill(pid, SIGTERM)
            Self.activeDaemonPID = 0
        }
    }

    private func callRPC(method: String, params: [Any]) async throws -> Any? {
        var req = URLRequest(url: rpcURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": UUID().uuidString,
            "method": method,
            "params": params
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, _) = try await rpcSession.data(for: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let err = json["error"] as? [String: Any],
           let msg = err["message"] as? String {
            throw NSError(domain: "Aria2RPC", code: err["code"] as? Int ?? -1, userInfo: [
                NSLocalizedDescriptionKey: msg
            ])
        }
        return json["result"]
    }

    // MARK: - Native MEGA AES-128-CTR Streaming Downloader

    private struct MegaTaskState {
        let item: ResolvedFileItem
        let megaKey: String
        let targetURL: URL
        var status: String
        var completedLength: Int64
        var totalLength: Int64
        var downloadSpeed: Int64
        var errorMessage: String?
        var task: Task<Void, Never>?
    }

    private var megaTasks: [String: MegaTaskState] = [:]

    private func startMegaDownload(for item: ResolvedFileItem, megaKey: String, directory: URL) async throws -> String {
        let gid = "mega-\(UUID().uuidString)"
        let targetURL = directory.appendingPathComponent(item.fileName)
        if FileManager.default.fileExists(atPath: targetURL.path) {
            try? FileManager.default.removeItem(at: targetURL)
        }
        FileManager.default.createFile(atPath: targetURL.path, contents: nil)

        megaTasks[gid] = MegaTaskState(
            item: item,
            megaKey: megaKey,
            targetURL: targetURL,
            status: "active",
            completedLength: 0,
            totalLength: item.sizeBytes ?? 0,
            downloadSpeed: 0,
            errorMessage: nil,
            task: nil
        )
        launchMegaStream(gid: gid, resumeOffset: 0)
        return gid
    }

    private func pauseMegaDownload(gid: String) {
        guard var state = megaTasks[gid] else { return }
        state.task?.cancel()
        state.task = nil
        state.status = "paused"
        state.downloadSpeed = 0
        megaTasks[gid] = state
    }

    private func resumeMegaDownload(gid: String) async throws {
        guard var state = megaTasks[gid] else {
            throw NSError(domain: "MEGA", code: 404, userInfo: [NSLocalizedDescriptionKey: "MEGA task not found."])
        }
        let existingSize = (try? FileManager.default.attributesOfItem(atPath: state.targetURL.path)[.size] as? NSNumber)?.int64Value ?? state.completedLength
        state.status = "active"
        state.errorMessage = nil
        megaTasks[gid] = state
        launchMegaStream(gid: gid, resumeOffset: existingSize)
    }

    private func cancelMegaDownload(gid: String) {
        guard let state = megaTasks.removeValue(forKey: gid) else { return }
        state.task?.cancel()
    }

    private func queryMegaStatus(gid: String) -> Aria2TaskStatus {
        guard let state = megaTasks[gid] else {
            return Aria2TaskStatus(
                gid: gid,
                status: "removed",
                completedLength: 0,
                totalLength: 0,
                downloadSpeed: 0,
                connections: 0,
                errorMessage: nil,
                localPath: nil
            )
        }
        return Aria2TaskStatus(
            gid: gid,
            status: state.status,
            completedLength: state.completedLength,
            totalLength: state.totalLength,
            downloadSpeed: state.downloadSpeed,
            connections: state.status == "active" ? 1 : 0,
            errorMessage: state.errorMessage,
            localPath: state.targetURL.path
        )
    }

    private func launchMegaStream(gid: String, resumeOffset: Int64) {
        guard let state = megaTasks[gid] else { return }
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                guard let url = URL(string: state.item.directURL) else { throw URLError(.badURL) }

                var b64 = state.megaKey
                    .replacingOccurrences(of: "-", with: "+")
                    .replacingOccurrences(of: "_", with: "/")
                    .replacingOccurrences(of: ",", with: "")
                while b64.count % 4 != 0 { b64.append("=") }
                guard let keyData = Data(base64Encoded: b64), keyData.count >= 32 else {
                    throw NSError(domain: "MEGA", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid MEGA decryption key."])
                }

                var aesKey = [UInt8](repeating: 0, count: 16)
                for i in 0..<16 {
                    aesKey[i] = keyData[i] ^ keyData[i + 16]
                }

                let alignedOffset = resumeOffset & ~15
                var skipBytes = Int(resumeOffset - alignedOffset)
                let blockCounter = UInt64(alignedOffset / 16).bigEndian
                var iv = [UInt8](repeating: 0, count: 16)
                for i in 0..<8 { iv[i] = keyData[16 + i] }
                withUnsafeBytes(of: blockCounter) { ptr in
                    for i in 0..<8 { iv[8 + i] = ptr[i] }
                }

                var cryptor: CCCryptorRef?
                let createStatus = CCCryptorCreateWithMode(
                    CCOperation(kCCDecrypt),
                    CCMode(kCCModeCTR),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCPadding(ccNoPadding),
                    iv,
                    aesKey,
                    16,
                    nil,
                    0,
                    0,
                    CCModeOptions(kCCModeOptionCTR_BE),
                    &cryptor
                )
                guard createStatus == kCCSuccess, let cryptorRef = cryptor else {
                    throw NSError(domain: "MEGA", code: Int(createStatus), userInfo: [NSLocalizedDescriptionKey: "Failed to initialize AES-128-CTR decryptor."])
                }
                defer { CCCryptorRelease(cryptorRef) }

                var req = URLRequest(url: url)
                if alignedOffset > 0 {
                    req.setValue("bytes=\(alignedOffset)-", forHTTPHeaderField: "Range")
                }

                let (bytes, response) = try await URLSession.shared.bytes(for: req)
                if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                    throw NSError(domain: "MEGA", code: http.statusCode, userInfo: [
                        NSLocalizedDescriptionKey: "MEGA CDN returned HTTP \(http.statusCode)."
                    ])
                }

                let totalLen: Int64
                if state.totalLength > 0 {
                    totalLen = state.totalLength
                } else if let http = response as? HTTPURLResponse, http.expectedContentLength > 0 {
                    totalLen = alignedOffset + http.expectedContentLength
                } else {
                    totalLen = 0
                }

                let handle = try FileHandle(forUpdating: state.targetURL)
                defer { try? handle.close() }
                try handle.seek(toOffset: UInt64(resumeOffset))

                var buffer = [UInt8]()
                buffer.reserveCapacity(65_536)
                var decrypted = [UInt8](repeating: 0, count: 65_536)
                var completed = resumeOffset
                var lastTick = Date()
                var bytesSinceTick: Int64 = 0

                func flushBuffer() throws {
                    guard !buffer.isEmpty else { return }
                    if decrypted.count < buffer.count {
                        decrypted = [UInt8](repeating: 0, count: buffer.count)
                    }
                    var outLen = 0
                    let st = CCCryptorUpdate(cryptorRef, buffer, buffer.count, &decrypted, decrypted.count, &outLen)
                    guard st == kCCSuccess else {
                        throw NSError(domain: "MEGA", code: Int(st), userInfo: [NSLocalizedDescriptionKey: "AES-128-CTR decryption failed."])
                    }
                    if outLen > skipBytes {
                        let writeData = Data(decrypted[skipBytes..<outLen])
                        try handle.write(contentsOf: writeData)
                        let written = Int64(writeData.count)
                        completed += written
                        bytesSinceTick += written
                        skipBytes = 0
                    } else {
                        skipBytes -= outLen
                    }
                    buffer.removeAll(keepingCapacity: true)
                }

                for try await byte in bytes {
                    try Task.checkCancellation()
                    buffer.append(byte)
                    if buffer.count >= 65_536 {
                        try flushBuffer()
                        let now = Date()
                        let dt = now.timeIntervalSince(lastTick)
                        if dt >= 0.35 {
                            let speed = Int64(Double(bytesSinceTick) / dt)
                            await self.updateMegaProgress(gid: gid, completed: completed, total: totalLen, speed: speed)
                            lastTick = now
                            bytesSinceTick = 0
                        }
                    }
                }

                try Task.checkCancellation()
                try flushBuffer()
                await self.finishMegaDownload(gid: gid, completed: completed, total: max(totalLen, completed))
            } catch is CancellationError {
                // Paused or cancelled cleanly
            } catch {
                await self.failMegaDownload(gid: gid, error: error.localizedDescription)
            }
        }
        megaTasks[gid]?.task = task
    }

    private func updateMegaProgress(gid: String, completed: Int64, total: Int64, speed: Int64) {
        guard var state = megaTasks[gid], state.status == "active" else { return }
        state.completedLength = completed
        if total > 0 { state.totalLength = total }
        state.downloadSpeed = speed
        megaTasks[gid] = state
    }

    private func finishMegaDownload(gid: String, completed: Int64, total: Int64) {
        guard var state = megaTasks[gid] else { return }
        state.status = "complete"
        state.completedLength = completed
        state.totalLength = total
        state.downloadSpeed = 0
        state.task = nil
        megaTasks[gid] = state
    }

    private func failMegaDownload(gid: String, error: String) {
        guard var state = megaTasks[gid], state.status == "active" else { return }
        state.status = "error"
        state.downloadSpeed = 0
        state.errorMessage = error
        state.task = nil
        megaTasks[gid] = state
    }
}
