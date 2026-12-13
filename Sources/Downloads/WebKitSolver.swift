import AppKit
import Foundation
import SwiftUI
import WebKit

@MainActor
final class WebKitSolver: NSObject, ObservableObject, WKNavigationDelegate {
    static let shared = WebKitSolver()

    let webView: WKWebView
    @Published var currentActivity: String = "Idle"
    @Published var isBusy: Bool = false
    @Published var isPresentingSheet: Bool = false
    @Published var sheetTitle: String = "Security Verification"

    private var lockQueue: [CheckedContinuation<Void, Never>] = []
    private var isLocked = false
    private var userCancelledChallenge = false
    private var capturedRedirectURL: String?
    private var captureRedirectFilter: ((URL) -> Bool)?

    override private init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let rect = NSRect(x: 0, y: 0, width: 520, height: 360)
        let wv = WKWebView(frame: rect, configuration: config)
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15"
        self.webView = wv
        super.init()
        self.webView.navigationDelegate = self
    }

    private func showSolverWindow(title: String) {
        userCancelledChallenge = false
        sheetTitle = title
        isPresentingSheet = true
    }

    private func hideSolverWindow() {
        isPresentingSheet = false
    }

    func cancelChallenge() {
        userCancelledChallenge = true
        isPresentingSheet = false
    }

    private func acquireLock() async {
        if !isLocked {
            isLocked = true
            isBusy = true
            return
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            lockQueue.append(cont)
        }
    }

    private func releaseLock() {
        if !lockQueue.isEmpty {
            let next = lockQueue.removeFirst()
            next.resume()
        } else {
            isLocked = false
            isBusy = false
            currentActivity = "Idle"
            hideSolverWindow()
        }
    }

    private func sendTrustedClick(domX: Double, domY: Double) {
        let bounds = webView.bounds
        let height = bounds.height > 0 ? bounds.height : 360
        let localPt = NSPoint(x: CGFloat(domX), y: height - CGFloat(domY))
        let pt = webView.convert(localPt, to: nil)
        let winNum = webView.window?.windowNumber ?? 0
        let now = ProcessInfo.processInfo.systemUptime

        if let move = NSEvent.mouseEvent(
            with: .mouseMoved, location: pt, modifierFlags: [],
            timestamp: now, windowNumber: winNum, context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0.0
        ),
        let down = NSEvent.mouseEvent(
            with: .leftMouseDown, location: pt, modifierFlags: [],
            timestamp: now + 0.02, windowNumber: winNum, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1.0
        ),
        let up = NSEvent.mouseEvent(
            with: .leftMouseUp, location: pt, modifierFlags: [],
            timestamp: now + 0.07, windowNumber: winNum, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 0.0
        ) {
            webView.mouseMoved(with: move)
            webView.mouseDown(with: down)
            webView.mouseUp(with: up)
        }
    }

    private func evalJSON(_ js: String) async -> [String: Any]? {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(js) { res, _ in
                if let str = res as? String,
                   let data = str.data(using: .utf8),
                   let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    continuation.resume(returning: dict)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// Generates a Cloudflare Turnstile token by loading a minimal shim with the target host's baseURL in an un-occluded panel.
    func solveVikingTurnstile(pageURL: String, sitekey: String = "0x4AAAAAAAgbsMNBuk2d3Qp6", action: String? = nil) async throws -> String {
        await acquireLock()
        defer { releaseLock() }
        try Task.checkCancellation()

        currentActivity = "Verifying Turnstile Challenge…"
        showSolverWindow(title: "Verifying Turnstile Challenge…")

        let actionField = action.map { "action: \"\($0)\"," } ?? ""
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="UTF-8">
        <title>Turnstile Verification</title>
        <style>
            body { background: #1c1c1e; color: #f2f2f7; font-family: -apple-system, BlinkMacSystemFont, sans-serif; display: flex; flex-direction: column; align-items: center; justify-content: center; height: 100vh; margin: 0; }
            .card { background: #2c2c2e; padding: 24px 32px; border-radius: 12px; box-shadow: 0 8px 24px rgba(0,0,0,0.3); text-align: center; }
            h3 { margin: 0 0 14px 0; font-weight: 600; font-size: 14px; color: #ebebf5; }
            p { margin: 10px 0 0 0; font-size: 11.5px; color: #8e8e93; }
        </style>
        <script>
        window.TOKEN = "";
        function cloudflareCallback(token) { window.TOKEN = token; }
        function showCaptcha() {
            turnstile.render("#captcha", {
                sitekey: "\(sitekey)",
                \(actionField)
                theme: "dark",
                callback: cloudflareCallback
            });
        }
        </script>
        <script src="https://challenges.cloudflare.com/turnstile/v0/api.js?onload=showCaptcha" defer></script>
        </head>
        <body>
            <div class="card">
                <h3>Cloudflare Turnstile Verification</h3>
                <div id="captcha"></div>
                <p>This window will close automatically once verified.</p>
            </div>
        </body>
        </html>
        """

        guard let base = URL(string: pageURL) else {
            throw URLError(.badURL)
        }
        webView.loadHTMLString(html, baseURL: base)

        let checkJS = """
        (function() {
            var cap = document.getElementById("captcha");
            var r = cap ? cap.getBoundingClientRect() : null;
            return JSON.stringify({
                token: window.TOKEN || "",
                x: r ? r.left : 0,
                y: r ? r.top : 0,
                h: r ? r.height : 0
            });
        })()
        """

        for tick in 1...24 {
            try await Task.sleep(nanoseconds: 1_200_000_000)
            if userCancelledChallenge { throw CancellationError() }
            guard let info = await evalJSON(checkJS) else { continue }
            if let token = info["token"] as? String, !token.isEmpty {
                return token
            }
            if let h = info["h"] as? Double, h > 20,
               let x = info["x"] as? Double, let y = info["y"] as? Double {
                if tick % 2 == 0 {
                    sendTrustedClick(domX: x + 28, domY: y + 32)
                }
            }
        }

        throw NSError(domain: "WebKitSolver", code: 408, userInfo: [
            NSLocalizedDescriptionKey: "Timed out waiting for Cloudflare Turnstile token."
        ])
    }

    /// Loads a FileDitch landing page in WebKit, solves Turnstile + Proof-of-Work, and extracts the signed download link.
    func solveFileDitchPage(pageURL: String) async throws -> (directURL: String, fileName: String, sizeText: String) {
        await acquireLock()
        defer { releaseLock() }
        try Task.checkCancellation()

        currentActivity = "Solving FileDitch Turnstile & Proof-of-Work…"
        showSolverWindow(title: "Verifying FileDitch Challenge…")

        guard let url = URL(string: pageURL) else {
            throw URLError(.badURL)
        }
        webView.load(URLRequest(url: url))

        let checkJS = """
        (function() {
            var dl = document.querySelector("a.btn[download], a.btn-main[href], a[download][href], .controls a[href]");
            var pow = document.querySelector(".verifying-overlay, form#pow-form");
            var sizeEl = document.querySelector(".size, .file-size, .filesize");
            var box = Array.from(document.querySelectorAll("div")).find(e => {
                var r = e.getBoundingClientRect();
                return r.height > 60 && r.height < 75 && r.top > 100 && r.top < 480;
            });
            var br = box ? box.getBoundingClientRect() : null;
            return JSON.stringify({
                title: document.title || "",
                dl: dl ? (dl.href || "") : "",
                size: sizeEl ? (sizeEl.innerText || "") : "",
                hasPow: !!pow,
                bx: br ? br.left : 0,
                by: br ? br.top : 0,
                bh: br ? br.height : 0
            });
        })()
        """

        for tick in 1...28 {
            try await Task.sleep(nanoseconds: 1_300_000_000)
            if userCancelledChallenge { throw CancellationError() }
            guard let info = await evalJSON(checkJS) else { continue }
            let title = info["title"] as? String ?? ""
            let dl = info["dl"] as? String ?? ""
            let size = (info["size"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let hasPow = info["hasPow"] as? Bool ?? false

            if hasPow {
                currentActivity = "Computing FileDitch Proof-of-Work…"
            }

            if !dl.isEmpty && dl.hasPrefix("http") {
                let cleanTitle = title.isEmpty || title.contains("Just a moment")
                    ? ResolvedFileItem.inferFilename(from: pageURL)
                    : title
                return (directURL: dl, fileName: cleanTitle, sizeText: size.isEmpty ? "—" : size)
            }

            if let bh = info["bh"] as? Double, bh > 20,
               let bx = info["bx"] as? Double, let by = info["by"] as? Double {
                if tick % 2 == 0 {
                    sendTrustedClick(domX: bx + 30, domY: by + 34)
                }
            }
        }

        throw NSError(domain: "WebKitSolver", code: 408, userInfo: [
            NSLocalizedDescriptionKey: "Timed out waiting for FileDitch challenge to complete."
        ])
    }

    /// Loads a Qiwi or MegaDB landing page in WebKit, solves Cloudflare/Turnstile challenges, and extracts the direct download URL and filename.
    func solveQiwiOrMegaDBPage(pageURL: String, hostName: String) async throws -> (directURL: String, fileName: String, sizeText: String) {
        await acquireLock()
        defer { releaseLock() }
        try Task.checkCancellation()

        currentActivity = "Solving \(hostName) challenge…"
        showSolverWindow(title: "Verifying \(hostName) Challenge…")

        guard let url = URL(string: pageURL) else {
            throw URLError(.badURL)
        }
        webView.load(URLRequest(url: url))

        let checkJS = """
        (function() {
            var title = document.title || "";
            var spyder = document.querySelector("a[href*='spyderrock.com'], a[href*='?pt='], a.btn-dow[href], a[download][href], a#downloadButton[href], a[href*='download'][href*='mediafire.com'], video source[src*='krakencloud.net']");
            var dl = spyder ? (spyder.href || spyder.src || "") : "";
            if (!dl) {
                var scram = document.querySelector("[data-scrambled-url]");
                if (scram) { try { dl = atob(scram.getAttribute("data-scrambled-url") || ""); } catch(e) {} }
            }
            var h1 = document.querySelector("h1, .page_MainHeading__32_22, .file-name");
            var nameText = h1 ? (h1.innerText || "") : title;
            var box = Array.from(document.querySelectorAll("div")).find(e => {
                var r = e.getBoundingClientRect();
                return r.height > 60 && r.height < 78 && r.top > 80 && r.top < 500;
            });
            var br = box ? box.getBoundingClientRect() : null;
            return JSON.stringify({
                title: title,
                nameText: nameText,
                dl: dl,
                bx: br ? br.left : 0,
                by: br ? br.top : 0,
                bh: br ? br.height : 0
            });
        })()
        """

        for tick in 1...25 {
            try await Task.sleep(nanoseconds: 1_200_000_000)
            if userCancelledChallenge { throw CancellationError() }
            guard let info = await evalJSON(checkJS) else { continue }
            let title = (info["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let nameText = (info["nameText"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let dl = (info["dl"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            if !dl.isEmpty && dl.hasPrefix("http") {
                let cleanName = (!nameText.isEmpty && !nameText.lowercased().contains("just a moment"))
                    ? nameText
                    : ResolvedFileItem.inferFilename(from: dl)
                return (directURL: dl, fileName: cleanName, sizeText: "—")
            }

            // Qiwi deterministic spyderrock.com URL once Cloudflare passes and title contains filename.ext
            if hostName == "Qiwi",
               !title.isEmpty,
               !title.lowercased().contains("just a moment"),
               !title.lowercased().contains("attention required") {
                let cleanTitle = title.replacingOccurrences(of: " - Qiwi", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                let ext = (cleanTitle as NSString).pathExtension
                let fileID = url.lastPathComponent
                if !ext.isEmpty && !fileID.isEmpty {
                    let direct = "https://spyderrock.com/\(fileID).\(ext)"
                    return (directURL: direct, fileName: cleanTitle, sizeText: "—")
                }
            }

            if let bh = info["bh"] as? Double, bh > 20,
               let bx = info["bx"] as? Double, let by = info["by"] as? Double {
                if tick % 2 == 0 {
                    sendTrustedClick(domX: bx + 30, domY: by + 34)
                }
            }
        }

        throw NSError(domain: "WebKitSolver", code: 408, userInfo: [
            NSLocalizedDescriptionKey: "Timed out waiting for \(hostName) challenge to complete."
        ])
    }

    /// Loads a Buzzheavier page in WebKit (passing Cloudflare if needed) and fetches the HX-Redirect direct link.
    func solveBuzzheavierPage(pageURL: String) async throws -> (directURL: String, fileName: String) {
        await acquireLock()
        defer { releaseLock() }
        try Task.checkCancellation()

        currentActivity = "Solving Buzzheavier challenge…"
        showSolverWindow(title: "Verifying Buzzheavier Challenge…")

        guard let url = URL(string: pageURL) else {
            throw URLError(.badURL)
        }
        webView.load(URLRequest(url: url))

        let checkJS = """
        (function() {
            var title = document.title || "";
            var hx = document.querySelector("[hx-get*='/download']");
            var dlPath = hx ? hx.getAttribute("hx-get") : (location.pathname.replace(/\\/+$/, "") + "/download");
            var ready = !title.toLowerCase().includes("just a moment") && (hx !== null || document.body.innerText.length > 80);
            if (ready && !window.__bhFetching) {
                window.__bhFetching = true;
                fetch(dlPath, {
                    headers: { "HX-Request": "true", "HX-Current-URL": location.href }
                }).then(r => {
                    window.__bhDirect = r.headers.get("HX-Redirect") || r.headers.get("hx-redirect") || "";
                }).catch(() => { window.__bhFetching = false; });
            }
            return JSON.stringify({ title: title, direct: window.__bhDirect || "" });
        })()
        """

        for _ in 1...25 {
            try await Task.sleep(nanoseconds: 1_200_000_000)
            if userCancelledChallenge { throw CancellationError() }
            guard let info = await evalJSON(checkJS) else { continue }
            let direct = (info["direct"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !direct.isEmpty, direct.hasPrefix("http") {
                let title = (info["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanName = (!title.isEmpty && !title.lowercased().contains("just a moment"))
                    ? title
                    : ResolvedFileItem.inferFilename(from: direct)
                return (directURL: direct, fileName: cleanName)
            }
        }

        throw NSError(domain: "WebKitSolver", code: 408, userInfo: [
            NSLocalizedDescriptionKey: "Timed out waiting for Buzzheavier challenge to complete."
        ])
    }

    /// Loads a Workupload page in WebKit, clears any anti-bot JS check, and queries getDownloadServer.
    func solveWorkuploadPage(
        pageURL: String,
        fileID: String,
        isArchive: Bool
    ) async throws -> (directURL: String, fileName: String, sizeText: String) {
        await acquireLock()
        defer { releaseLock() }
        try Task.checkCancellation()

        currentActivity = "Solving Workupload security check…"
        showSolverWindow(title: "Verifying Workupload Challenge…")

        guard let url = URL(string: pageURL) else {
            throw URLError(.badURL)
        }
        webView.load(URLRequest(url: url))

        let primaryEndpoint = isArchive
            ? "/api/archive/getDownloadServer/\(fileID)"
            : "/api/file/getDownloadServer/\(fileID)"
        let fallbackEndpoint = "/api/file/getDownloadServer/\(fileID)"

        let checkJS = """
        (function() {
            var title = document.title || "";
            var lowerTitle = title.toLowerCase();
            if (lowerTitle.includes("file not found") || lowerTitle.includes("404")) {
                return JSON.stringify({ notFound: true, title: title });
            }
            var bodyLen = document.body ? (document.body.innerText || "").length : 0;
            var isChallenge = lowerTitle.includes("are you a human") || lowerTitle.includes("just a moment") || lowerTitle.includes("security check");
            var sizeEl = document.querySelector("[class*='filesize'], .file-size");
            var sizeText = sizeEl ? (sizeEl.innerText || "").trim() : "";

            if (!isChallenge && bodyLen > 80 && !window.__wuFetching) {
                window.__wuFetching = true;
                var tryFetch = function(ep, nextEp) {
                    fetch(ep, {
                        headers: { "X-Requested-With": "XMLHttpRequest" }
                    }).then(function(r) { return r.json(); }).then(function(j) {
                        if (j && (j.success === true || j.success === 1) && j.data && j.data.url) {
                            window.__wuDirect = j.data.url;
                        } else if (nextEp) {
                            tryFetch(nextEp, null);
                        } else {
                            window.__wuFetching = false;
                        }
                    }).catch(function() {
                        if (nextEp) { tryFetch(nextEp, null); }
                        else { window.__wuFetching = false; }
                    });
                };
                var primary = "\(primaryEndpoint)";
                var fallback = "\(fallbackEndpoint)";
                tryFetch(primary, primary !== fallback ? fallback : null);
            }
            return JSON.stringify({
                title: title,
                sizeText: sizeText,
                direct: window.__wuDirect || "",
                notFound: false
            });
        })()
        """

        for _ in 1...30 {
            try await Task.sleep(nanoseconds: 1_200_000_000)
            if userCancelledChallenge { throw CancellationError() }
            guard let info = await evalJSON(checkJS) else { continue }
            if info["notFound"] as? Bool == true {
                throw NSError(domain: "Workupload", code: 404, userInfo: [
                    NSLocalizedDescriptionKey: "Workupload file not found or removed."
                ])
            }
            let direct = (info["direct"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !direct.isEmpty, direct.hasPrefix("http") {
                let rawTitle = (info["title"] as? String ?? "")
                    .replacingOccurrences(of: " - workupload", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let sizeText = (info["sizeText"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return (directURL: direct, fileName: rawTitle, sizeText: sizeText)
            }
        }

        throw NSError(domain: "WebKitSolver", code: 408, userInfo: [
            NSLocalizedDescriptionKey: "Timed out waiting for Workupload security check to complete."
        ])
    }

    /// Loads a FuckingFast page in WebKit, clears any Cloudflare challenge, and extracts the direct dl.fuckingfast.co URL.
    func solveFuckingFastPage(pageURL: String) async throws -> (directURL: String, fileName: String, sizeText: String) {
        await acquireLock()
        defer { releaseLock() }
        try Task.checkCancellation()

        currentActivity = "Solving FuckingFast Cloudflare check…"
        showSolverWindow(title: "Verifying FuckingFast Challenge…")

        guard let url = URL(string: pageURL) else {
            throw URLError(.badURL)
        }
        webView.load(URLRequest(url: url))

        let checkJS = """
        (function() {
            var title = document.title || "";
            var html = document.documentElement ? document.documentElement.innerHTML : "";
            var text = document.body ? (document.body.innerText || "") : "";
            var lowerTitle = title.toLowerCase();
            var isCf = lowerTitle.indexOf("just a moment") !== -1 || lowerTitle.indexOf("attention required") !== -1;

            var direct = window.__ffDirect || "";
            if (!direct) {
                var mWin = html.match(/window\\.open\\(["'](https?:\\/\\/[^"']+\\/dl\\/[^"']+)["']/);
                if (mWin) {
                    direct = mWin[1];
                } else {
                    var dlLink = document.querySelector("a[href*='/dl/']");
                    if (dlLink && dlLink.href) direct = dlLink.href;
                }
            }

            if (!direct && !isCf && html.length > 200 && !window.__ffFetching) {
                window.__ffFetching = true;
                var parts = location.pathname.replace(/^\\/+|\\/+$/g, "").split("/");
                var fid = (parts[0] === "f" && parts.length > 1) ? parts[1] : parts[0];
                if (fid) {
                    fetch("/f/" + fid + "/go", {
                        method: "POST",
                        headers: {
                            "HX-Request": "true",
                            "HX-Current-URL": location.href
                        }
                    }).then(function(r) {
                        var h = r.headers.get("hx-redirect") || r.headers.get("HX-Redirect") || "";
                        if (h) {
                            window.__ffDirect = h;
                        } else if (r.url && r.url.indexOf("/dl/") !== -1) {
                            window.__ffDirect = r.url;
                        }
                    }).catch(function() {});
                }
            }

            var sizeM = text.match(/Size:\\s*([0-9.,]+\\s*[KMGT]?i?B)/i);
            var box = Array.from(document.querySelectorAll("div")).find(e => {
                var r = e.getBoundingClientRect();
                return r.height > 60 && r.height < 75 && r.top > 100 && r.top < 480;
            });
            var br = box ? box.getBoundingClientRect() : null;
            return JSON.stringify({
                title: title,
                isCf: isCf,
                direct: direct,
                size: sizeM ? sizeM[1] : "",
                bx: br ? br.left : 0,
                by: br ? br.top : 0,
                bh: br ? br.height : 0
            });
        })()
        """

        for tick in 1...35 {
            try await Task.sleep(nanoseconds: tick == 1 ? 700_000_000 : 1_100_000_000)
            if userCancelledChallenge { throw CancellationError() }
            guard let info = await evalJSON(checkJS) else { continue }
            let title = info["title"] as? String ?? ""
            let isCf = info["isCf"] as? Bool ?? false
            let direct = info["direct"] as? String ?? ""
            let size = (info["size"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            if !direct.isEmpty && direct.hasPrefix("http") {
                let cleanTitle = (title.isEmpty || isCf)
                    ? ResolvedFileItem.inferFilename(from: pageURL)
                    : title.trimmingCharacters(in: .whitespacesAndNewlines)
                return (directURL: direct, fileName: cleanTitle, sizeText: size.isEmpty ? "—" : size)
            }

            if isCf,
               let bh = info["bh"] as? Double, bh > 20,
               let bx = info["bx"] as? Double, let by = info["by"] as? Double {
                if tick % 2 == 0 {
                    sendTrustedClick(domX: bx + 30, domY: by + 34)
                }
            }
        }

        throw NSError(domain: "WebKitSolver", code: 408, userInfo: [
            NSLocalizedDescriptionKey: "Timed out waiting for FuckingFast challenge to complete."
        ])
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if let url = navigationAction.request.url,
           let filter = captureRedirectFilter,
           filter(url) {
            capturedRedirectURL = url.absoluteString
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    /// Loads a Send.now / Send.cm page in WebKit, clears Cloudflare Managed Challenge, submits the download form, and captures the datatransfer.to stream URL.
    func solveSendCmPage(pageURL: String) async throws -> (directURL: String, fileName: String, sizeText: String) {
        await acquireLock()
        defer {
            captureRedirectFilter = nil
            capturedRedirectURL = nil
            releaseLock()
        }
        try Task.checkCancellation()

        currentActivity = "Solving Send.now challenge…"
        showSolverWindow(title: "Verifying Send.now Challenge…")

        guard let url = URL(string: pageURL) else {
            throw URLError(.badURL)
        }

        capturedRedirectURL = nil
        captureRedirectFilter = { targetURL in
            let host = (targetURL.host ?? "").lowercased()
            if host.contains("datatransfer.to") {
                return true
            }
            if !host.isEmpty && !host.contains("send.now") && !host.contains("send.cm") && !host.contains("cloudflare") && !host.contains("google") {
                return true
            }
            return false
        }

        webView.load(URLRequest(url: url))

        let checkJS = """
        (function() {
            var title = document.title || "";
            var bodyText = (document.body ? document.body.innerText : "") || "";
            var lowerBody = bodyText.toLowerCase();
            var limitReached = lowerBody.includes("reached your download limit") || lowerBody.includes("allowance in the last 24");
            var notFound = lowerBody.includes("file not found") || lowerBody.includes("file was removed");
            var btn = document.querySelector("#downloadbtn, button[type='submit'][name='method_free'], input[type='submit']");
            var randInput = document.querySelector("input[name='rand']");
            var qr = document.querySelector("h6#qr.modal-title, #qr");
            var nameText = qr ? (qr.innerText || "").trim() : "";
            if (!nameText || nameText.toLowerCase() === "qr code" || nameText.toLowerCase() === "share") {
                var cleanTitle = title.replace(/\\s*-\\s*Send\\.(now|cm).*$/i, "").replace(/^Download\\s+/i, "").trim();
                if (cleanTitle && !cleanTitle.toLowerCase().includes("just a moment") && !cleanTitle.toLowerCase().includes("send.")) {
                    nameText = cleanTitle;
                } else {
                    nameText = "";
                }
            }
            var btnText = btn ? (btn.innerText || btn.value || "").trim() : "";
            var box = Array.from(document.querySelectorAll("div")).find(e => {
                var r = e.getBoundingClientRect();
                return r.height > 60 && r.height < 78 && r.top > 80 && r.top < 500;
            });
            var br = box ? box.getBoundingClientRect() : null;
            return JSON.stringify({
                title: title,
                limitReached: limitReached,
                notFound: notFound,
                hasForm: !!(btn || randInput),
                nameText: nameText,
                btnText: btnText,
                bx: br ? br.left : 0,
                by: br ? br.top : 0,
                bh: br ? br.height : 0
            });
        })()
        """

        var formSubmitted = false
        var extractedName = ""
        var extractedSize = "—"

        for tick in 1...30 {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            if userCancelledChallenge { throw CancellationError() }

            if let captured = capturedRedirectURL, !captured.isEmpty {
                let finalName = !extractedName.isEmpty ? extractedName : ResolvedFileItem.inferFilename(from: captured)
                return (directURL: captured, fileName: finalName, sizeText: extractedSize)
            }

            guard let info = await evalJSON(checkJS) else { continue }
            if info["limitReached"] as? Bool == true {
                throw NSError(domain: "Send.cm", code: 429, userInfo: [
                    NSLocalizedDescriptionKey: "Send.now 24h free download limit reached (10 GB/day)."
                ])
            }
            if info["notFound"] as? Bool == true {
                throw NSError(domain: "Send.cm", code: 404, userInfo: [
                    NSLocalizedDescriptionKey: "Send.now file not found or removed."
                ])
            }
            let hasForm = info["hasForm"] as? Bool ?? false

            if hasForm && !formSubmitted {
                extractedName = (info["nameText"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let btnText = (info["btnText"] as? String ?? "")
                if let r1 = btnText.range(of: "["), let r2 = btnText.range(of: "]", range: r1.upperBound..<btnText.endIndex) {
                    extractedSize = String(btnText[r1.upperBound..<r2.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                }

                formSubmitted = true
                let submitJS = """
                (function() {
                    var btn = document.querySelector("#downloadbtn");
                    if (btn) { btn.click(); return "clicked"; }
                    var form = document.querySelector("form[name='F1']") || document.querySelector("form");
                    if (form) { form.submit(); return "submitted"; }
                    return "none";
                })()
                """
                _ = try? await webView.evaluateJavaScript(submitJS)
                continue
            }

            if !hasForm,
               let bh = info["bh"] as? Double, bh > 20,
               let bx = info["bx"] as? Double, let by = info["by"] as? Double {
                if tick % 2 == 0 {
                    sendTrustedClick(domX: bx + 30, domY: by + 34)
                }
            }
        }

        throw NSError(domain: "WebKitSolver", code: 408, userInfo: [
            NSLocalizedDescriptionKey: "Timed out waiting for Send.now challenge to complete."
        ])
    }
}

struct SolverWebViewRepresentable: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if webView.superview !== nsView {
            webView.translatesAutoresizingMaskIntoConstraints = false
            nsView.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.leadingAnchor.constraint(equalTo: nsView.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: nsView.trailingAnchor),
                webView.topAnchor.constraint(equalTo: nsView.topAnchor),
                webView.bottomAnchor.constraint(equalTo: nsView.bottomAnchor)
            ])
        }
    }
}

struct SolverSheetView: View {
    @ObservedObject var solver: WebKitSolver

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(solver.sheetTitle)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button("Cancel") {
                    solver.cancelChallenge()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            SolverWebViewRepresentable(webView: solver.webView)
                .frame(width: 520, height: 360)
        }
        .frame(width: 520)
    }
}
