import CommonCrypto
import Foundation
import Network

extension Notification.Name {
    static let clickNLoadURLs = Notification.Name("DownloadsClickNLoadURLs")
}

@MainActor
final class ClickNLoadServer {
    static let shared = ClickNLoadServer()

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.downloads.clicknload", qos: .utility)

    private init() {}

    func start() {
        guard listener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: 9666)
            let newListener = try NWListener(using: params)
            newListener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            newListener.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    Task { @MainActor in self?.listener = nil }
                }
            }
            newListener.start(queue: queue)
            listener = newListener
        } catch {
            listener = nil
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private nonisolated func handleConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveHTTP(on: conn, buffer: Data())
    }

    private nonisolated func receiveHTTP(on conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                conn.cancel()
                return
            }
            var accumulated = buffer
            if let data { accumulated.append(data) }

            if let headerRange = accumulated.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = accumulated.subdata(in: 0..<headerRange.lowerBound)
                let bodyStart = headerRange.upperBound
                let headerStr = String(data: headerData, encoding: .utf8) ?? ""
                let contentLength = Self.parseContentLength(headerStr)

                if accumulated.count - bodyStart >= contentLength || isComplete {
                    let bodyEnd = min(accumulated.count, bodyStart + max(0, contentLength))
                    let bodyData = accumulated.subdata(in: bodyStart..<bodyEnd)
                    let response = self.processHTTPRequest(header: headerStr, body: bodyData)
                    conn.send(content: response, completion: .contentProcessed { _ in
                        conn.cancel()
                    })
                    return
                }
            }

            if isComplete || error != nil {
                conn.cancel()
                return
            }
            self.receiveHTTP(on: conn, buffer: accumulated)
        }
    }

    private nonisolated static func parseContentLength(_ header: String) -> Int {
        for line in header.components(separatedBy: "\r\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length",
               let len = Int(parts[1].trimmingCharacters(in: .whitespaces)) {
                return len
            }
        }
        return 0
    }

    private nonisolated func processHTTPRequest(header: String, body: Data) -> Data {
        let firstLine = header.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        let method = parts.first.map(String.init) ?? "GET"
        let path = parts.count > 1 ? String(parts[1]).components(separatedBy: "?").first ?? "/" : "/"

        if method == "OPTIONS" {
            return httpResponse(status: "204 No Content", contentType: "text/plain", body: "")
        }

        if path == "/jdcheck.js" {
            return httpResponse(
                status: "200 OK",
                contentType: "application/javascript",
                body: "jdownloader=true;\nvar version='18507';\n"
            )
        }

        if path == "/flash" || (path == "/flash/add" && method == "GET") {
            return httpResponse(status: "200 OK", contentType: "text/plain", body: "JDownloader\n")
        }

        let formStr = String(data: body, encoding: .utf8) ?? ""
        let params = Self.parseFormURLEncoded(formStr)

        if path == "/flash/add", let urlsRaw = params["urls"] {
            let urls = Self.extractURLs(from: urlsRaw)
            if !urls.isEmpty {
                Task { @MainActor in
                    NotificationCenter.default.post(name: .clickNLoadURLs, object: urls)
                }
            }
            return httpResponse(status: "200 OK", contentType: "text/plain", body: "success\n")
        }

        if path == "/flash/addcrypted2",
           let jk = params["jk"],
           let crypted = params["crypted"],
           let decrypted = Self.decryptCNL2(jk: jk, crypted: crypted) {
            let urls = Self.extractURLs(from: decrypted)
            if !urls.isEmpty {
                Task { @MainActor in
                    NotificationCenter.default.post(name: .clickNLoadURLs, object: urls)
                }
            }
            return httpResponse(status: "200 OK", contentType: "text/plain", body: "success\n")
        }

        return httpResponse(status: "404 Not Found", contentType: "text/plain", body: "not found")
    }

    private nonisolated func httpResponse(status: String, contentType: String, body: String) -> Data {
        let bodyData = Data(body.utf8)
        let headers = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType); charset=utf-8",
            "Content-Length: \(bodyData.count)",
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Methods: GET, POST, OPTIONS",
            "Access-Control-Allow-Headers: Content-Type",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        var data = Data(headers.utf8)
        data.append(bodyData)
        return data
    }

    private nonisolated static func parseFormURLEncoded(_ body: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let key = String(kv[0]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(kv[0])
            let val = String(kv[1]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(kv[1])
            result[key] = val
        }
        return result
    }

    private nonisolated static let hexKeyRegex = try? NSRegularExpression(pattern: #"([0-9a-fA-F]{32})"#)

    private nonisolated static func decryptCNL2(jk: String, crypted: String) -> String? {
        guard let regex = hexKeyRegex else { return nil }
        let range = NSRange(jk.startIndex..<jk.endIndex, in: jk)
        guard let match = regex.firstMatch(in: jk, range: range),
              let hexRange = Range(match.range(at: 1), in: jk) else {
            return nil
        }
        let hexKey = String(jk[hexRange])
        guard let keyData = dataFromHex(hexKey), keyData.count == 16 else { return nil }

        let normalizedB64 = crypted
            .replacingOccurrences(of: " ", with: "+")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let encData = Data(base64Encoded: normalizedB64), !encData.isEmpty else { return nil }

        let outCapacity = encData.count + kCCBlockSizeAES128
        var out = Data(count: outCapacity)
        var outLen = 0
        let status = out.withUnsafeMutableBytes { outBuf in
            encData.withUnsafeBytes { inBuf in
                keyData.withUnsafeBytes { keyBuf in
                    CCCrypt(
                        CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyBuf.baseAddress, kCCKeySizeAES128,
                        keyBuf.baseAddress, // CNL2 uses key as IV
                        inBuf.baseAddress, encData.count,
                        outBuf.baseAddress, outCapacity,
                        &outLen
                    )
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return String(data: out.prefix(outLen), encoding: .utf8)?
            .trimmingCharacters(in: CharacterSet(charactersIn: "\0\r\n "))
    }

    private nonisolated static func dataFromHex(_ hex: String) -> Data? {
        var data = Data(capacity: hex.count / 2)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            guard next <= hex.endIndex, let byte = UInt8(hex[idx..<next], radix: 16) else { return nil }
            data.append(byte)
            idx = next
        }
        return data
    }

    private nonisolated static func extractURLs(from text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .flatMap { $0.components(separatedBy: .whitespaces) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix("http://") || $0.hasPrefix("https://") }
    }
}
