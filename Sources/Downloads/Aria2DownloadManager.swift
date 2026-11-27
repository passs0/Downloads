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
            "--max-concurrent-downloads=5",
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

    func startDownload(for item: ResolvedFileItem, directory: URL) async throws -> String {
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

        let threads = item.effectiveThreads
        var options: [String: Any] = [
            "dir": directory.path,
            "out": item.fileName,
            "max-connection-per-server": "\(threads)",
            "split": "\(threads)",
            "min-split-size": "4M",
            "continue": shouldContinue ? "true" : "false",
            "allow-overwrite": allowOverwrite ? "true" : "false",
            "auto-file-renaming": "false",
            "file-allocation": "none",
            "user-agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36"
        ]

        var headers: [String] = []
        if let token = item.cookieToken, !token.isEmpty {
            headers.append("Cookie: accountToken=\(token)")
        }
        if !headers.isEmpty {
            options["header"] = headers
        }
        if let ref = item.refererURL, !ref.isEmpty {
            options["referer"] = ref
        }

        let result = try await callRPC(method: "aria2.addUri", params: [[item.directURL], options])
        guard let gid = result as? String else {
            throw NSError(domain: "Aria2", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Failed to start aria2c download task."
            ])
        }
        return gid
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
        _ = try await callRPC(method: "aria2.pause", params: [gid])
    }

    func resumeDownload(gid: String) async throws {
        _ = try await callRPC(method: "aria2.unpause", params: [gid])
    }

    func cancelDownload(gid: String) async {
        _ = try? await callRPC(method: "aria2.forceRemove", params: [gid])
        _ = try? await callRPC(method: "aria2.removeDownloadResult", params: [gid])
    }

    func queryStatus(gid: String) async throws -> Aria2TaskStatus {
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

    func shutdownDaemon() {
        if let proc = daemonProcess, proc.isRunning {
            proc.terminate()
        }
        daemonProcess = nil
        Self.activeDaemonPID = 0
    }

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
}
