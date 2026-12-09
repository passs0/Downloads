import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct GroupedFileRow: Identifiable {
    let groupKey: String
    let primary: ResolvedFileItem
    let mirrors: [ResolvedFileItem]

    var id: UUID { primary.id }
}

@MainActor
final class ResolverViewModel: ObservableObject {
    @Published var items: [ResolvedFileItem] = [] {
        didSet {
            if !isRestoringLibrary {
                scheduleSaveLibrary()
            }
        }
    }
    @Published var selectedFilter: SidebarFilter = .all
    @Published var selectedItemIDs: Set<UUID> = []
    @Published var preferredMirrorIDs: [String: UUID] = [:]
    @Published var expandedGroupKeys: Set<String> = []
    @Published var urlInput: String = ""
    @Published var passwordInput: String = ""
    @Published var searchText: String = ""
    @Published var showPasswordField: Bool = false
    @Published var showInspector: Bool = true
    @Published var statusBannerText: String?
    @Published var detectedClipboardURLs: [String] = []
    @Published var downloadDirectory: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads") {
        didSet {
            UserDefaults.standard.set(downloadDirectory.path, forKey: "DownloadsFolderPath")
        }
    }

    private var pollTask: Task<Void, Never>?
    private var clipboardTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var resolutionTasks: [UUID: Task<Void, Never>] = [:]
    private var isRestoringLibrary = false
    private var terminateObserver: NSObjectProtocol?
    private var lastPasteboardChangeCount: Int = NSPasteboard.general.changeCount
    private var dismissedClipboardText: String?
    private var clipboardRawText: String = ""

    private static var libraryFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }

    init() {
        if let savedPath = UserDefaults.standard.string(forKey: "DownloadsFolderPath"),
           FileManager.default.fileExists(atPath: savedPath) {
            self.downloadDirectory = URL(fileURLWithPath: savedPath, isDirectory: true)
        }
        loadLibrary()
        startProgressPollingLoop()
        startClipboardWatcher()
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.saveLibraryNow()
            }
        }
    }

    deinit {
        pollTask?.cancel()
        clipboardTask?.cancel()
        saveTask?.cancel()
        if let obs = terminateObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    private func scheduleSaveLibrary() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.saveLibraryNow()
        }
    }

    private func saveLibraryNow() {
        let snapshot = items
        let url = Self.libraryFileURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func loadLibrary() {
        guard let data = try? Data(contentsOf: Self.libraryFileURL),
              var loaded = try? JSONDecoder().decode([ResolvedFileItem].self, from: data) else {
            return
        }

        isRestoringLibrary = true
        var toReResolve: [ResolvedFileItem] = []

        for idx in loaded.indices {
            if case .resolving = loaded[idx].status {
                loaded[idx].status = .queued
                toReResolve.append(loaded[idx])
            } else if case .queued = loaded[idx].status {
                toReResolve.append(loaded[idx])
            }

            switch loaded[idx].downloadState {
            case .starting:
                loaded[idx].downloadState = .idle
            case .downloading(let gid, let completed, let total, _, _):
                let controlPath = downloadDirectory.appendingPathComponent(loaded[idx].fileName + ".aria2").path
                if FileManager.default.fileExists(atPath: controlPath) {
                    loaded[idx].downloadState = .paused(gid: gid, completedBytes: completed, totalBytes: total)
                } else {
                    loaded[idx].downloadState = .idle
                }
            default:
                break
            }

            if !loaded[idx].downloadState.isCompleted,
               let completedPath = existingCompletedPath(for: loaded[idx]) {
                loaded[idx].downloadState = .completed(localPath: completedPath)
            }
        }

        items = loaded
        isRestoringLibrary = false

        if selectedItemIDs.isEmpty, let first = groupedRows.first?.primary {
            selectedItemIDs = [first.id]
        }

        for pending in toReResolve {
            resolveSingleItem(pending, password: passwordInput.isEmpty ? nil : passwordInput)
        }
    }

    var filteredItems: [ResolvedFileItem] {
        items.filter { item in
            let matchesSidebar: Bool
            switch selectedFilter {
            case .all:
                matchesSidebar = true
            case .resolved:
                matchesSidebar = item.status.isResolved
            case .downloading:
                switch item.downloadState {
                case .starting, .downloading, .paused:
                    matchesSidebar = true
                default:
                    matchesSidebar = false
                }
            case .completed:
                if case .completed = item.downloadState {
                    matchesSidebar = true
                } else {
                    matchesSidebar = false
                }
            case .resolving:
                matchesSidebar = item.status.isResolving
            case .failed:
                if item.status.isFailed {
                    matchesSidebar = true
                } else if case .failed = item.downloadState {
                    matchesSidebar = true
                } else {
                    matchesSidebar = false
                }
            case .host(let h):
                matchesSidebar = item.host == h
            }

            guard matchesSidebar else { return false }
            if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
            let q = searchText.lowercased()
            return item.fileName.lowercased().contains(q)
                || item.sourceURL.lowercased().contains(q)
                || item.directURL.lowercased().contains(q)
                || item.host.rawValue.lowercased().contains(q)
        }
    }

    var selectedItems: [ResolvedFileItem] {
        groupedRows.map(\.primary).filter { selectedItemIDs.contains($0.id) }
    }

    var selectedItem: ResolvedFileItem? {
        if selectedItemIDs.count == 1, let id = selectedItemIDs.first {
            return groupedRows.map(\.primary).first(where: { $0.id == id })
                ?? filteredItems.first(where: { $0.id == id })
        }
        if selectedItemIDs.isEmpty {
            return groupedRows.first?.primary ?? filteredItems.first
        }
        return nil
    }

    func fileGroupKey(for item: ResolvedFileItem) -> String {
        let norm = normalizedComparisonName(item.fileName)
        if item.status.isResolved && !norm.isEmpty && norm != "unknown" {
            return norm
        }
        return item.id.uuidString
    }

    var groupedRows: [GroupedFileRow] {
        let base = filteredItems
        if case .host = selectedFilter {
            return base.map { GroupedFileRow(groupKey: $0.id.uuidString, primary: $0, mirrors: [$0]) }
        }

        var order: [String] = []
        var buckets: [String: [ResolvedFileItem]] = [:]
        for item in base {
            let key = fileGroupKey(for: item)
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = [item]
            } else {
                buckets[key]?.append(item)
            }
        }

        return order.compactMap { key in
            guard let group = buckets[key], !group.isEmpty else { return nil }
            let primary: ResolvedFileItem
            if let active = group.first(where: { $0.downloadState.isActive || $0.downloadState.isPaused || $0.downloadState.isCompleted }) {
                primary = active
            } else if let prefID = preferredMirrorIDs[key], let pref = group.first(where: { $0.id == prefID }) {
                primary = pref
            } else if let resolved = group.first(where: { $0.status.isResolved }) {
                primary = resolved
            } else {
                primary = group[0]
            }
            return GroupedFileRow(groupKey: key, primary: primary, mirrors: group)
        }
    }

    func isGroupExpanded(_ key: String) -> Bool {
        expandedGroupKeys.contains(key)
    }

    func toggleGroupExpanded(_ key: String) {
        if expandedGroupKeys.contains(key) {
            expandedGroupKeys.remove(key)
        } else {
            expandedGroupKeys.insert(key)
        }
    }

    func mirrors(for item: ResolvedFileItem) -> [ResolvedFileItem] {
        let key = fileGroupKey(for: item)
        return items.filter { fileGroupKey(for: $0) == key }
    }

    func selectMirror(_ mirror: ResolvedFileItem, replacing current: ResolvedFileItem) {
        let key = fileGroupKey(for: mirror)
        preferredMirrorIDs[key] = mirror.id
        if selectedItemIDs.contains(current.id) {
            selectedItemIDs.remove(current.id)
            selectedItemIDs.insert(mirror.id)
        }
    }

    func count(for filter: SidebarFilter) -> Int {
        switch filter {
        case .all:
            return items.count
        case .resolved:
            return items.filter { $0.status.isResolved }.count
        case .downloading:
            return items.filter {
                switch $0.downloadState {
                case .starting, .downloading, .paused: return true
                default: return false
                }
            }.count
        case .completed:
            return items.filter {
                if case .completed = $0.downloadState { return true }
                return false
            }.count
        case .resolving:
            return items.filter { $0.status.isResolving }.count
        case .failed:
            return items.filter {
                if $0.status.isFailed { return true }
                if case .failed = $0.downloadState { return true }
                return false
            }.count
        case .host(let h):
            return items.filter { $0.host == h }.count
        }
    }

    // MARK: - Link Resolution

    func addAndResolveURLs(from rawText: String, password: String? = nil) {
        let lines = rawText
            .components(separatedBy: .newlines)
            .flatMap { $0.components(separatedBy: .whitespaces) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix("http://") || $0.hasPrefix("https://") }

        guard !lines.isEmpty else { return }

        var newItems: [ResolvedFileItem] = []
        for urlStr in lines {
            let host = SupportedHost.detect(from: urlStr)
            let item = ResolvedFileItem(
                sourceURL: urlStr,
                host: host,
                status: .resolving(step: "Queued…")
            )
            items.insert(item, at: 0)
            newItems.append(item)
        }

        if selectedItemIDs.isEmpty, let first = newItems.first {
            selectedItemIDs = [first.id]
        }

        urlInput = ""

        for item in newItems {
            resolveSingleItem(item, password: password)
        }
    }

    func pasteAndResolveFromClipboard() {
        let extracted = Self.extractClipboardURLs(from: NSPasteboard.general, supportedOnly: false)
        if !extracted.urls.isEmpty {
            let joined = extracted.urls.joined(separator: "\n")
            addAndResolveURLs(from: joined, password: passwordInput.isEmpty ? nil : passwordInput)
            dismissedClipboardText = extracted.fingerprint
            detectedClipboardURLs = []
            return
        }

        if let str = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !str.isEmpty {
            urlInput = str
        } else {
            showToast("Clipboard does not contain any text or links")
        }
    }

    func acceptDetectedClipboardURLs() {
        guard !detectedClipboardURLs.isEmpty else { return }
        let joined = detectedClipboardURLs.joined(separator: "\n")
        dismissedClipboardText = clipboardRawText
        withAnimation(.easeInOut(duration: 0.2)) {
            detectedClipboardURLs = []
        }
        addAndResolveURLs(from: joined, password: passwordInput.isEmpty ? nil : passwordInput)
    }

    func dismissDetectedClipboardURLs() {
        dismissedClipboardText = clipboardRawText
        withAnimation(.easeInOut(duration: 0.2)) {
            detectedClipboardURLs = []
        }
    }

    private func startClipboardWatcher() {
        clipboardTask?.cancel()
        clipboardTask = Task { [weak self] in
            // Check once immediately on launch, then poll changeCount every 1s.
            self?.checkClipboardForLinks(force: true)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { break }
                self?.checkClipboardForLinks(force: false)
            }
        }
    }

    private static let linkDetector: NSDataDetector? = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static let hrefRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"href\s*=\s*["'](https?://[^"']+)["']"#,
        options: [.caseInsensitive]
    )

    private static func extractClipboardURLs(
        from pb: NSPasteboard,
        supportedOnly: Bool
    ) -> (urls: [String], fingerprint: String) {
        var candidates: [String] = []
        var seen = Set<String>()

        func appendCandidate(_ rawURL: String) {
            let decoded = rawURL
                .replacingOccurrences(of: "&amp;", with: "&")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard decoded.hasPrefix("http://") || decoded.hasPrefix("https://") else { return }
            if supportedOnly && SupportedHost.detect(from: decoded) == .unknown { return }
            if seen.insert(decoded).inserted {
                candidates.append(decoded)
            }
        }

        // 1. Direct URL pasteboard item (e.g., dragged/copied bookmark or link)
        if let urlStr = pb.string(forType: .URL) {
            appendCandidate(urlStr)
        }

        // 2. HTML hyperlinks (<a href="...">text</a> copied from browsers/apps)
        if let htmlStr = pb.string(forType: .html) ?? pb.data(forType: .html).flatMap({ String(data: $0, encoding: .utf8) }),
           let regex = hrefRegex {
            let range = NSRange(htmlStr.startIndex..<htmlStr.endIndex, in: htmlStr)
            for match in regex.matches(in: htmlStr, options: [], range: range) {
                if match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: htmlStr) {
                    appendCandidate(String(htmlStr[r]))
                }
            }
        }

        // 3. RTF hyperlinks (NSAttributedString .link attribute from Notes, Mail, TextEdit, etc.)
        if let rtfData = pb.data(forType: .rtf),
           let attr = try? NSAttributedString(
            data: rtfData,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
           ) {
            let fullRange = NSRange(location: 0, length: attr.length)
            attr.enumerateAttribute(.link, in: fullRange, options: []) { value, _, _ in
                if let url = value as? URL {
                    appendCandidate(url.absoluteString)
                } else if let str = value as? String {
                    appendCandidate(str)
                }
            }
        }

        // 4. Plain text URLs (raw URLs, Markdown, prose)
        if let raw = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let detector = linkDetector {
            let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
            for match in detector.matches(in: raw, options: [], range: range) {
                if let url = match.url?.absoluteString {
                    appendCandidate(url)
                }
            }
        }

        let fingerprint = candidates.joined(separator: "\n")
        return (candidates, fingerprint)
    }

    private func checkClipboardForLinks(force: Bool) {
        let currentCount = NSPasteboard.general.changeCount
        guard force || currentCount != lastPasteboardChangeCount else { return }
        lastPasteboardChangeCount = currentCount

        let result = Self.extractClipboardURLs(from: NSPasteboard.general, supportedOnly: true)
        guard !result.urls.isEmpty else { return }
        if result.fingerprint == dismissedClipboardText { return }

        let existing = Set(items.map(\.sourceURL)).union(detectedClipboardURLs)
        let newlyDetected = result.urls.filter { !existing.contains($0) }

        if !newlyDetected.isEmpty {
            clipboardRawText = result.fingerprint
            withAnimation(.easeInOut(duration: 0.2)) {
                detectedClipboardURLs.append(contentsOf: newlyDetected)
            }
        }
    }

    func retryItem(_ item: ResolvedFileItem) {
        updateItem(id: item.id) {
            $0.status = .resolving(step: "Retrying…")
            $0.downloadState = .idle
        }
        if let updated = items.first(where: { $0.id == item.id }) {
            resolveSingleItem(updated, password: passwordInput.isEmpty ? nil : passwordInput)
        }
    }

    func retryAllFailed() {
        let failed = items.filter { $0.status.isFailed }
        for item in failed {
            retryItem(item)
        }
    }

    func refreshLink(for item: ResolvedFileItem, autoResume: Bool = false) {
        guard !item.downloadState.isActive else {
            showToast("Pause the active download before refreshing its link")
            return
        }

        let previousDownloadState = item.downloadState
        let gidToClear = previousDownloadState.gid
        let password = passwordInput.isEmpty ? nil : passwordInput

        updateItem(id: item.id) {
            $0.status = .resolving(step: "Refreshing session & direct link…")
        }

        resolutionTasks[item.id]?.cancel()
        resolutionTasks[item.id] = Task {
            defer { resolutionTasks.removeValue(forKey: item.id) }
            if let gidToClear, autoResume || previousDownloadState.isPaused == false {
                await Aria2DownloadManager.shared.cancelDownload(gid: gidToClear)
            }

            do {
                try Task.checkCancellation()
                let resolvedList = try await LinkResolverEngine.shared.resolve(
                    item: item,
                    password: password
                ) { [weak self] stepText in
                    self?.updateItem(id: item.id) {
                        $0.status = .resolving(step: stepText)
                    }
                }

                guard !Task.isCancelled, items.contains(where: { $0.id == item.id }) else { return }

                let matched = resolvedList.first(where: { $0.fileName == item.fileName }) ?? resolvedList.first
                guard let fresh = matched else {
                    updateItem(id: item.id) {
                        $0.status = .failed(error: "No files returned by host.")
                    }
                    return
                }

                updateItem(id: item.id) {
                    $0.fileName = fresh.fileName
                    $0.sizeText = fresh.sizeText
                    $0.sizeBytes = fresh.sizeBytes
                    $0.directURL = fresh.directURL
                    $0.alternateURL = fresh.alternateURL
                    $0.cookieToken = fresh.cookieToken
                    $0.md5Hash = fresh.md5Hash
                    $0.refererURL = fresh.refererURL
                    $0.resumability = fresh.resumability
                    $0.archiveEntries = fresh.archiveEntries
                    $0.status = .resolved
                    if case .paused = previousDownloadState, !autoResume {
                        $0.downloadState = previousDownloadState
                    } else {
                        $0.downloadState = .idle
                    }
                }

                if autoResume, let updated = items.first(where: { $0.id == item.id }) {
                    startDownload(for: updated)
                } else {
                    showToast("Refreshed link for \(fresh.fileName)")
                }
            } catch {
                guard !Task.isCancelled, items.contains(where: { $0.id == item.id }) else { return }
                updateItem(id: item.id) {
                    $0.status = .failed(error: error.localizedDescription)
                }
            }
        }
    }

    func refreshAllLinks() {
        let candidates = items.filter { !$0.downloadState.isActive }
        guard !candidates.isEmpty else { return }
        for item in candidates {
            refreshLink(for: item, autoResume: false)
        }
    }

    func diskFiles(for item: ResolvedFileItem) -> [URL] {
        var candidates: [URL] = []
        if case .completed(let path) = item.downloadState {
            candidates.append(URL(fileURLWithPath: path))
        }
        let mainFile = downloadDirectory.appendingPathComponent(item.fileName)
        let aria2File = downloadDirectory.appendingPathComponent(item.fileName + ".aria2")
        if !candidates.contains(mainFile) {
            candidates.append(mainFile)
        }
        candidates.append(aria2File)
        return candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func removeItem(_ item: ResolvedFileItem) {
        removeItems([item])
    }

    func removeItems(_ targets: [ResolvedFileItem]) {
        guard !targets.isEmpty else { return }
        let allDiskFiles = targets.flatMap { diskFiles(for: $0) }
        if allDiskFiles.isEmpty {
            performRemoveItems(targets, deleteFiles: false)
            return
        }

        let alert = NSAlert()
        if targets.count == 1, let single = targets.first {
            alert.messageText = "Remove “\(single.fileName)”?"
            alert.informativeText = "This item has downloaded data on disk. Do you also want to delete the file(s) from disk?"
        } else {
            alert.messageText = "Remove \(targets.count) Selected Items?"
            alert.informativeText = "Some selected items have downloaded data on disk. Do you also want to delete those file(s) from disk?"
        }
        alert.alertStyle = .warning

        let deleteBtn = alert.addButton(withTitle: "Remove & Delete Files")
        deleteBtn.hasDestructiveAction = true
        alert.addButton(withTitle: "Keep Files")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            performRemoveItems(targets, deleteFiles: true)
        case .alertSecondButtonReturn:
            performRemoveItems(targets, deleteFiles: false)
        default:
            break
        }
    }

    private func performRemoveItems(_ targets: [ResolvedFileItem], deleteFiles: Bool) {
        let removeIDs = Set(targets.map(\.id))
        for id in removeIDs {
            resolutionTasks[id]?.cancel()
            resolutionTasks.removeValue(forKey: id)
        }
        let filesToDelete = deleteFiles ? targets.flatMap { diskFiles(for: $0) } : []
        let gids = targets.compactMap { $0.downloadState.gid }

        items.removeAll { removeIDs.contains($0.id) }
        selectedItemIDs.subtract(removeIDs)
        if selectedItemIDs.isEmpty, let first = filteredItems.first {
            selectedItemIDs = [first.id]
        }
        if case .host(let h) = selectedFilter, count(for: .host(h)) == 0 {
            selectedFilter = .all
        }

        Task {
            for gid in gids {
                await Aria2DownloadManager.shared.cancelDownload(gid: gid)
            }
            if !gids.isEmpty {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if deleteFiles {
                for url in filesToDelete {
                    try? FileManager.default.removeItem(at: url)
                }
                if !filesToDelete.isEmpty {
                    let msg = targets.count == 1
                        ? "Removed and deleted \(targets[0].fileName) from disk"
                        : "Removed \(targets.count) items and deleted files from disk"
                    showToast(msg)
                }
            }
        }
    }

    func clearResolved() {
        let toRemove = items.filter { $0.status.isResolved && !$0.downloadState.isActive }
        guard !toRemove.isEmpty else { return }

        let allDiskFiles = toRemove.flatMap { diskFiles(for: $0) }
        if allDiskFiles.isEmpty {
            performClearResolved(toRemove, deleteFiles: false)
            return
        }

        let alert = NSAlert()
        alert.messageText = "Clear \(toRemove.count) Resolved Item\(toRemove.count == 1 ? "" : "s")?"
        alert.informativeText = "Some cleared items have downloaded files on disk. Do you also want to delete those files from disk?"
        alert.alertStyle = .warning

        let deleteBtn = alert.addButton(withTitle: "Clear & Delete Files")
        deleteBtn.hasDestructiveAction = true
        alert.addButton(withTitle: "Keep Files")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            performClearResolved(toRemove, deleteFiles: true)
        case .alertSecondButtonReturn:
            performClearResolved(toRemove, deleteFiles: false)
        default:
            break
        }
    }

    func clearDownloaded() {
        let toRemove = items.filter { $0.downloadState.isCompleted }
        guard !toRemove.isEmpty else { return }

        let allDiskFiles = toRemove.flatMap { diskFiles(for: $0) }
        if allDiskFiles.isEmpty {
            performClearResolved(toRemove, deleteFiles: false)
            return
        }

        let alert = NSAlert()
        alert.messageText = "Clear \(toRemove.count) Downloaded Item\(toRemove.count == 1 ? "" : "s")?"
        alert.informativeText = "Do you want to keep the downloaded file(s) on disk or delete them?"
        alert.alertStyle = .informational

        alert.addButton(withTitle: "Keep Files")
        let deleteBtn = alert.addButton(withTitle: "Delete Files")
        deleteBtn.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            performClearResolved(toRemove, deleteFiles: false)
        case .alertSecondButtonReturn:
            performClearResolved(toRemove, deleteFiles: true)
        default:
            break
        }
    }

    private func normalizedComparisonName(_ raw: String) -> String {
        let decoded = raw.removingPercentEncoding ?? raw
        let lower = decoded.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let unified = lower
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "+", with: " ")
        return unified
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private func isSameFile(_ a: ResolvedFileItem, _ b: ResolvedFileItem) -> Bool {
        let nameA = normalizedComparisonName(a.fileName)
        let nameB = normalizedComparisonName(b.fileName)
        guard !nameA.isEmpty, nameA != "unknown", !nameB.isEmpty, nameB != "unknown" else { return false }

        if nameA == nameB {
            if let sa = a.sizeBytes, let sb = b.sizeBytes, sa > 0, sb > 0 {
                return abs(sa - sb) <= 1024
            }
            return true
        }

        // Fallback: exact byte-size + extension match for files > 1 MB (handles Send.cm / host filename mangling)
        if let sa = a.sizeBytes, let sb = b.sizeBytes, sa > 1_048_576, sa == sb {
            let extA = (nameA as NSString).pathExtension
            let extB = (nameB as NSString).pathExtension
            if !extA.isEmpty && extA == extB {
                return true
            }
        }

        return false
    }

    private func existingCompletedPath(for candidate: ResolvedFileItem) -> String? {
        for existing in items where existing.id != candidate.id {
            if case .completed(let path) = existing.downloadState, isSameFile(existing, candidate) {
                return path
            }
        }
        let cleanName = candidate.fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, cleanName != "Unknown" else { return nil }
        let fileURL = downloadDirectory.appendingPathComponent(cleanName)
        let aria2URL = downloadDirectory.appendingPathComponent(cleanName + ".aria2")
        if FileManager.default.fileExists(atPath: fileURL.path) && !FileManager.default.fileExists(atPath: aria2URL.path) {
            return fileURL.path
        }

        let targetNorm = normalizedComparisonName(cleanName)
        let targetExt = (targetNorm as NSString).pathExtension
        if let dirContents = try? FileManager.default.contentsOfDirectory(at: downloadDirectory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) {
            for url in dirContents where url.pathExtension.lowercased() != "aria2" {
                let aria2Companion = downloadDirectory.appendingPathComponent(url.lastPathComponent + ".aria2")
                guard !FileManager.default.fileExists(atPath: aria2Companion.path) else { continue }
                let entryNorm = normalizedComparisonName(url.lastPathComponent)
                if entryNorm == targetNorm {
                    return url.path
                }
                if let expectedSize = candidate.sizeBytes, expectedSize > 1_048_576,
                   !targetExt.isEmpty, (entryNorm as NSString).pathExtension == targetExt,
                   let vals = try? url.resourceValues(forKeys: [.fileSizeKey]),
                   let diskSize = vals.fileSize, Int64(diskSize) == expectedSize {
                    return url.path
                }
            }
        }
        return nil
    }

    private func markMatchingMirrorsCompleted(for completedItem: ResolvedFileItem, localPath: String) {
        var markedCount = 0
        for idx in items.indices {
            let other = items[idx]
            guard other.id != completedItem.id,
                  !other.downloadState.isCompleted,
                  !other.downloadState.isActive,
                  isSameFile(other, completedItem) else {
                continue
            }
            items[idx].downloadState = .completed(localPath: localPath)
            markedCount += 1
        }
        if markedCount > 0 {
            showToast("Marked \(markedCount) mirror link\(markedCount == 1 ? "" : "s") as downloaded")
        }
    }

    private func performClearResolved(_ toRemove: [ResolvedFileItem], deleteFiles: Bool) {
        let removeIDs = Set(toRemove.map(\.id))
        for id in removeIDs {
            resolutionTasks[id]?.cancel()
            resolutionTasks.removeValue(forKey: id)
        }
        let filesToDelete = deleteFiles ? toRemove.flatMap { diskFiles(for: $0) } : []
        let gids = toRemove.compactMap { $0.downloadState.gid }

        items.removeAll { removeIDs.contains($0.id) }
        selectedItemIDs.subtract(removeIDs)
        if selectedItemIDs.isEmpty, let first = filteredItems.first {
            selectedItemIDs = [first.id]
        }
        if case .host(let h) = selectedFilter, count(for: .host(h)) == 0 {
            selectedFilter = .all
        }

        Task {
            for gid in gids {
                await Aria2DownloadManager.shared.cancelDownload(gid: gid)
            }
            if !gids.isEmpty {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if deleteFiles {
                for url in filesToDelete {
                    try? FileManager.default.removeItem(at: url)
                }
                if !filesToDelete.isEmpty {
                    showToast("Cleared items and deleted files from disk")
                }
            }
        }
    }

    // MARK: - In-App aria2c Download Management

    func startDownload(for item: ResolvedFileItem) {
        guard item.status.isResolved, !item.directURL.isEmpty else { return }

        updateItem(id: item.id) {
            $0.downloadState = .starting
        }

        let targetDir = downloadDirectory
        let groupMirrors = mirrors(for: item)
        let pooledCount = Aria2DownloadManager.poolableURIs(primary: item, mirrors: groupMirrors).count
        Task {
            do {
                let gid = try await Aria2DownloadManager.shared.startDownload(
                    for: item,
                    mirrors: groupMirrors,
                    directory: targetDir
                )
                if pooledCount > 1 {
                    showToast("Pooling \(pooledCount) mirrors concurrently for \(item.fileName)")
                }
                updateItem(id: item.id) {
                    $0.downloadState = .downloading(
                        gid: gid,
                        completedBytes: 0,
                        totalBytes: $0.sizeBytes ?? 0,
                        speedBytesPerSec: 0,
                        connections: $0.effectiveThreads
                    )
                }
                showToast("Started aria2c download (\(item.effectiveThreads)× threads): \(item.fileName)")
            } catch {
                updateItem(id: item.id) {
                    $0.downloadState = .failed(gid: nil, error: error.localizedDescription)
                }
                showToast("Download failed to start: \(error.localizedDescription)")
            }
        }
    }

    func downloadArchiveEntry(_ entry: ArchiveEntry, parent: ResolvedFileItem) {
        let subItem = ResolvedFileItem(
            sourceURL: parent.sourceURL,
            host: parent.host,
            fileName: entry.shortName,
            sizeText: entry.formattedSize,
            sizeBytes: entry.sizeBytes,
            directURL: entry.directURL,
            resumability: .resumable(maxThreads: 8),
            status: .resolved
        )
        items.insert(subItem, at: 0)
        selectedItemIDs = [subItem.id]
        startDownload(for: subItem)
    }

    func pauseDownload(for item: ResolvedFileItem) {
        guard let gid = item.downloadState.gid else { return }
        Task {
            do {
                try await Aria2DownloadManager.shared.pauseDownload(gid: gid)
                if case .downloading(_, let completed, let total, _, _) = item.downloadState {
                    updateItem(id: item.id) {
                        $0.downloadState = .paused(gid: gid, completedBytes: completed, totalBytes: total)
                    }
                }
                showToast("Paused \(item.fileName)")
            } catch {
                showToast("Pause failed: \(error.localizedDescription)")
            }
        }
    }

    func resumeDownload(for item: ResolvedFileItem) {
        guard let gid = item.downloadState.gid else {
            startDownload(for: item)
            return
        }
        Task {
            do {
                try await Aria2DownloadManager.shared.resumeDownload(gid: gid)
                if case .paused(_, let completed, let total) = item.downloadState {
                    updateItem(id: item.id) {
                        $0.downloadState = .downloading(
                            gid: gid,
                            completedBytes: completed,
                            totalBytes: total,
                            speedBytesPerSec: 0,
                            connections: $0.effectiveThreads
                        )
                    }
                }
                showToast("Resumed \(item.fileName)")
            } catch {
                startDownload(for: item)
            }
        }
    }

    func cancelDownload(for item: ResolvedFileItem) {
        guard let gid = item.downloadState.gid else {
            updateItem(id: item.id) { $0.downloadState = .idle }
            return
        }
        Task {
            await Aria2DownloadManager.shared.cancelDownload(gid: gid)
            updateItem(id: item.id) {
                $0.downloadState = .idle
            }
            showToast("Cancelled download for \(item.fileName)")
        }
    }

    func revealInFinder(for item: ResolvedFileItem) {
        if case .completed(let path) = item.downloadState, FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            return
        }
        let candidate = downloadDirectory.appendingPathComponent(item.fileName)
        if FileManager.default.fileExists(atPath: candidate.path) {
            NSWorkspace.shared.activateFileViewerSelecting([candidate])
        } else {
            NSWorkspace.shared.open(downloadDirectory)
        }
    }

    func chooseDownloadDirectory() {
        let panel = NSOpenPanel()
        panel.title = "Choose Download Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = downloadDirectory

        if panel.runModal() == .OK, let url = panel.url {
            downloadDirectory = url
            showToast("Download folder set to \(url.lastPathComponent)")
        }
    }

    func openDLCFilePanel() {
        let panel = NSOpenPanel()
        panel.title = "Open .dlc Container"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        if let dlcType = UTType(filenameExtension: "dlc") {
            panel.allowedContentTypes = [dlcType]
        }

        if panel.runModal() == .OK {
            for url in panel.urls {
                importDLCFile(at: url)
            }
        }
    }

    func importDLCFile(at url: URL) {
        let fileName = url.lastPathComponent
        showToast("Decrypting \(fileName)…")
        Task {
            do {
                let links = try await LinkResolverEngine.shared.decryptDLC(fileURL: url)
                addAndResolveURLs(
                    from: links.joined(separator: "\n"),
                    password: passwordInput.isEmpty ? nil : passwordInput
                )
                showToast("Imported \(links.count) link\(links.count == 1 ? "" : "s") from \(fileName)")
            } catch {
                showToast("DLC error: \(error.localizedDescription)")
            }
        }
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
                    let url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else {
                        url = item as? URL
                    }
                    guard let fileURL = url else { return }
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if fileURL.pathExtension.lowercased() == "dlc" {
                            self.importDLCFile(at: fileURL)
                        } else if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                            self.addAndResolveURLs(from: text, password: self.passwordInput.isEmpty ? nil : self.passwordInput)
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { [weak self] item, _ in
                    let urlStr: String?
                    if let url = item as? URL {
                        urlStr = url.absoluteString
                    } else if let data = item as? Data {
                        urlStr = URL(dataRepresentation: data, relativeTo: nil)?.absoluteString
                    } else {
                        urlStr = nil
                    }
                    guard let s = urlStr else { return }
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.addAndResolveURLs(from: s, password: self.passwordInput.isEmpty ? nil : self.passwordInput)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { [weak self] item, _ in
                    let text: String?
                    if let s = item as? String {
                        text = s
                    } else if let data = item as? Data {
                        text = String(data: data, encoding: .utf8)
                    } else {
                        text = nil
                    }
                    guard let s = text else { return }
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.addAndResolveURLs(from: s, password: self.passwordInput.isEmpty ? nil : self.passwordInput)
                    }
                }
            }
        }
        return handled
    }

    private func startProgressPollingLoop() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let hasActive = self.items.contains {
                    if case .downloading = $0.downloadState { return true }
                    return false
                }
                let sleepNs: UInt64 = hasActive ? 500_000_000 : 3_000_000_000
                try? await Task.sleep(nanoseconds: sleepNs)
                if hasActive {
                    await self.pollActiveDownloads()
                }
            }
        }
    }

    private func pollActiveDownloads() async {
        let tracked = items.compactMap { item -> (UUID, String)? in
            switch item.downloadState {
            case .downloading(let gid, _, _, _, _):
                return (item.id, gid)
            default:
                return nil
            }
        }

        guard !tracked.isEmpty else {
            updateDockProgress()
            return
        }

        for (id, gid) in tracked {
            do {
                let info = try await Aria2DownloadManager.shared.queryStatus(gid: gid)
                updateItem(id: id) { item in
                    let total = info.totalLength > 0 ? info.totalLength : (item.sizeBytes ?? 0)
                    if total > 0 && item.sizeBytes == nil {
                        item.sizeBytes = total
                    }

                    switch info.status {
                    case "active", "waiting":
                        item.downloadState = .downloading(
                            gid: gid,
                            completedBytes: info.completedLength,
                            totalBytes: total,
                            speedBytesPerSec: info.downloadSpeed,
                            connections: max(1, info.connections)
                        )
                    case "paused":
                        item.downloadState = .paused(
                            gid: gid,
                            completedBytes: info.completedLength,
                            totalBytes: total
                        )
                    case "complete":
                        let path = info.localPath ?? self.downloadDirectory.appendingPathComponent(item.fileName).path
                        item.downloadState = .completed(localPath: path)
                        let completedSnapshot = item
                        Task { @MainActor [weak self] in
                            self?.markMatchingMirrorsCompleted(for: completedSnapshot, localPath: path)
                            DockAndNotificationManager.shared.notifyDownloadCompleted(
                                fileName: completedSnapshot.fileName,
                                sizeText: completedSnapshot.sizeText
                            )
                            await self?.handlePostDownloadTasks(item: completedSnapshot, localPath: path)
                        }
                    case "error":
                        let msg = info.errorMessage ?? "aria2c download error"
                        item.downloadState = .failed(gid: gid, error: msg)
                    case "removed":
                        item.downloadState = .idle
                    default:
                        break
                    }
                }
            } catch {
                // Keep existing state on transient RPC poll error
            }
        }

        updateDockProgress()
    }

    private func updateDockProgress() {
        var activePairs: [(completed: Int64, total: Int64)] = []
        var hasStarting = false
        for item in items {
            switch item.downloadState {
            case .starting:
                hasStarting = true
            case .downloading(_, let completed, let total, _, _):
                activePairs.append((completed: completed, total: total > 0 ? total : (item.sizeBytes ?? 0)))
            default:
                break
            }
        }
        DockAndNotificationManager.shared.updateDockProgress(activeDownloads: activePairs, hasStarting: hasStarting)
    }

    private func handlePostDownloadTasks(item: ResolvedFileItem, localPath: String) async {
        if AppSettings.shared.verifyChecksums, let expected = item.md5Hash, !expected.isEmpty {
            updateItem(id: item.id) { $0.checksumStatus = .verifying }
            let status = await PostDownloadManager.shared.verifyChecksum(filePath: localPath, expected: expected)
            updateItem(id: item.id) { $0.checksumStatus = status }
            if case .mismatch = status {
                showToast("Checksum mismatch for \(item.fileName)")
            }
        }

        if AppSettings.shared.autoExtractArchives {
            if let outcome = await PostDownloadManager.shared.extractIfReady(
                completedItem: item,
                localPath: localPath,
                allItems: items,
                password: AppSettings.shared.archivePassword,
                trashAfterExtract: AppSettings.shared.trashArchivesAfterExtract
            ) {
                showToast(outcome.message)
            }
        }
    }

    // MARK: - Clipboard & Notifications

    func removeSelectedItems() {
        let targets = expandedSelectedTargets()
        guard !targets.isEmpty else { return }
        removeItems(targets)
    }

    private func expandedSelectedTargets() -> [ResolvedFileItem] {
        let targets = selectedItems.flatMap { mirrors(for: $0) }
        return Array(Dictionary(targets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }).values)
    }

    func downloadSelectedItems() {
        for item in selectedItems where item.status.isResolved {
            switch item.downloadState {
            case .idle, .failed:
                startDownload(for: item)
            case .paused:
                resumeDownload(for: item)
            default:
                break
            }
        }
    }

    func downloadAllReadyItems() {
        let ready = groupedRows.map(\.primary).filter {
            $0.status.isResolved && ($0.downloadState == .idle || $0.downloadState.isPaused)
        }
        guard !ready.isEmpty else {
            showToast("No ready downloads in queue")
            return
        }
        for item in ready {
            if item.downloadState.isPaused {
                resumeDownload(for: item)
            } else {
                startDownload(for: item)
            }
        }
        showToast("Started \(ready.count) download\(ready.count == 1 ? "" : "s")")
    }

    func togglePauseSelectedItems() {
        for item in selectedItems {
            switch item.downloadState {
            case .downloading:
                pauseDownload(for: item)
            case .paused:
                resumeDownload(for: item)
            default:
                break
            }
        }
    }

    func refreshSelectedItems() {
        for item in selectedItems where !item.downloadState.isActive {
            refreshLink(for: item)
        }
    }

    func copySelectedOrAllDirectLinks() {
        let resolvedSelected = selectedItems.filter { $0.status.isResolved && !$0.directURL.isEmpty }
        if !resolvedSelected.isEmpty {
            let links = resolvedSelected.map(\.directURL).joined(separator: "\n")
            copyToClipboard(
                links,
                label: "Copied \(resolvedSelected.count) direct link\(resolvedSelected.count == 1 ? "" : "s") to clipboard"
            )
        } else {
            copyAllDirectLinks()
        }
    }

    func copyAllDirectLinks() {
        let links = filteredItems
            .filter { $0.status.isResolved && !$0.directURL.isEmpty }
            .map { $0.directURL }
        guard !links.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(links.joined(separator: "\n"), forType: .string)
        lastPasteboardChangeCount = NSPasteboard.general.changeCount
        showToast("Copied \(links.count) direct link\(links.count == 1 ? "" : "s") to clipboard")
    }

    func copyToClipboard(_ text: String, label: String = "Copied direct link") {
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        lastPasteboardChangeCount = NSPasteboard.general.changeCount
        showToast(label)
    }

    func showToast(_ message: String) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            statusBannerText = message
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if statusBannerText == message {
                withAnimation(.easeOut(duration: 0.2)) {
                    statusBannerText = nil
                }
            }
        }
    }

    private func resolveSingleItem(_ item: ResolvedFileItem, password: String?) {
        resolutionTasks[item.id]?.cancel()
        resolutionTasks[item.id] = Task {
            defer { resolutionTasks.removeValue(forKey: item.id) }
            do {
                let resolvedList = try await LinkResolverEngine.shared.resolve(
                    item: item,
                    password: password
                ) { [weak self] stepText in
                    self?.updateItem(id: item.id) {
                        $0.status = .resolving(step: stepText)
                    }
                }

                guard !Task.isCancelled, items.contains(where: { $0.id == item.id }) else { return }

                guard var first = resolvedList.first else {
                    updateItem(id: item.id) {
                        $0.status = .failed(error: "No files returned by host.")
                    }
                    return
                }

                if let existingPath = existingCompletedPath(for: first) {
                    first.downloadState = .completed(localPath: existingPath)
                }

                updateItem(id: item.id) {
                    $0 = first
                }

                if resolvedList.count > 1, let idx = items.firstIndex(where: { $0.id == item.id }) {
                    for var extra in resolvedList.dropFirst().reversed() {
                        if let existingPath = existingCompletedPath(for: extra) {
                            extra.downloadState = .completed(localPath: existingPath)
                        }
                        items.insert(extra, at: idx + 1)
                    }
                }
            } catch {
                guard !Task.isCancelled, items.contains(where: { $0.id == item.id }) else { return }
                updateItem(id: item.id) {
                    $0.status = .failed(error: error.localizedDescription)
                }
            }
        }
    }

    private func updateItem(id: UUID, transform: (inout ResolvedFileItem) -> Void) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        transform(&items[idx])
    }
}

// MARK: - Main ContentView

struct ContentView: View {
    @StateObject private var vm = ResolverViewModel()
    @ObservedObject private var solver = WebKitSolver.shared

    var body: some View {
        NavigationSplitView {
            SidebarView(vm: vm)
                .navigationSplitViewColumnWidth(min: 205, ideal: 225, max: 270)
        } detail: {
            ZStack {
                VStack(spacing: 0) {
                    AddLinkBarView(vm: vm)
                    Divider()
                    MainListAreaView(vm: vm)
                }
                .background(Color(nsColor: .windowBackgroundColor))

                if let banner = vm.statusBannerText {
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text(banner)
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                        .padding(.bottom, 42)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .inspector(isPresented: $vm.showInspector) {
                FileDetailInspectorView(vm: vm, solver: solver)
                    .inspectorColumnWidth(min: 295, ideal: 345, max: 450)
            }
            .onReceive(NotificationCenter.default.publisher(for: .pasteAndResolve)) { _ in
                vm.pasteAndResolveFromClipboard()
            }
            .onReceive(NotificationCenter.default.publisher(for: .removeSelected)) { _ in
                vm.removeSelectedItems()
            }
            .onReceive(NotificationCenter.default.publisher(for: .downloadSelected)) { _ in
                vm.downloadSelectedItems()
            }
            .onReceive(NotificationCenter.default.publisher(for: .downloadAllReady)) { _ in
                vm.downloadAllReadyItems()
            }
            .onReceive(NotificationCenter.default.publisher(for: .clickNLoadURLs)) { note in
                if let urls = note.object as? [String], !urls.isEmpty {
                    vm.addAndResolveURLs(
                        from: urls.joined(separator: "\n"),
                        password: vm.passwordInput.isEmpty ? nil : vm.passwordInput
                    )
                    vm.showToast("Added \(urls.count) Click'n'Load link\(urls.count == 1 ? "" : "s")")
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .togglePauseSelected)) { _ in
                vm.togglePauseSelectedItems()
            }
            .onReceive(NotificationCenter.default.publisher(for: .refreshSelected)) { _ in
                vm.refreshSelectedItems()
            }
            .onReceive(NotificationCenter.default.publisher(for: .copyDirectLinks)) { _ in
                vm.copySelectedOrAllDirectLinks()
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleInspector)) { _ in
                vm.showInspector.toggle()
            }
            .searchable(text: $vm.searchText, placement: .toolbar, prompt: "Search files or links")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        vm.pasteAndResolveFromClipboard()
                    } label: {
                        Label("Paste Link", systemImage: "doc.on.clipboard")
                    }
                    .help("Paste URLs from clipboard and resolve immediately")

                    Button {
                        vm.copyAllDirectLinks()
                    } label: {
                        Label("Copy All", systemImage: "doc.on.doc")
                    }
                    .disabled(!vm.filteredItems.contains(where: { $0.status.isResolved }))
                    .help("Copy all resolved direct download links")

                    Button {
                        vm.showInspector.toggle()
                    } label: {
                        Label("Inspector", systemImage: "sidebar.right")
                    }
                    .help("Toggle File Inspector")

                    Menu {
                        Button {
                            vm.openDLCFilePanel()
                        } label: {
                            Label("Open .dlc File…", systemImage: "doc.badge.plus")
                        }

                        Button {
                            vm.chooseDownloadDirectory()
                        } label: {
                            Label("Choose Download Folder…", systemImage: "folder")
                        }

                        Divider()

                        let selected = vm.selectedItems
                        if !selected.isEmpty {
                            Button {
                                for item in selected where !item.downloadState.isActive {
                                    vm.refreshLink(for: item)
                                }
                            } label: {
                                Label(
                                    selected.count > 1 ? "Refresh Selected (\(selected.count))" : "Refresh Selected Link",
                                    systemImage: "arrow.clockwise"
                                )
                            }
                            .keyboardShortcut("r", modifiers: [.command])
                            .disabled(selected.allSatisfy { $0.downloadState.isActive })

                            Button(role: .destructive) {
                                vm.removeItems(selected)
                            } label: {
                                Label(
                                    selected.count > 1 ? "Remove Selected (\(selected.count))…" : "Remove Selected…",
                                    systemImage: "trash"
                                )
                            }
                        }

                        Button {
                            vm.refreshAllLinks()
                        } label: {
                            Label("Refresh All Links", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(!vm.items.contains(where: { !$0.downloadState.isActive }))

                        Button {
                            vm.retryAllFailed()
                        } label: {
                            Label("Retry Failed Links", systemImage: "exclamationmark.arrow.circlepath")
                        }
                        .disabled(!vm.items.contains(where: { $0.status.isFailed }))

                        Divider()

                        Button {
                            vm.clearDownloaded()
                        } label: {
                            Label("Clear Downloaded…", systemImage: "checkmark.circle")
                        }
                        .disabled(!vm.items.contains(where: { $0.downloadState.isCompleted }))

                        Button(role: .destructive) {
                            vm.clearResolved()
                        } label: {
                            Label("Clear Resolved Items…", systemImage: "trash")
                        }
                        .disabled(!vm.items.contains(where: { $0.status.isResolved }))
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                    .menuIndicator(.hidden)
                    .help("More link and download actions")
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 860, minHeight: 580)
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: nil) { providers in
            vm.handleDrop(providers: providers)
        }
        .sheet(isPresented: $solver.isPresentingSheet) {
            SolverSheetView(solver: solver)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openDLCPanel)) { _ in
            vm.openDLCFilePanel()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openDLCFiles)) { note in
            if let urls = note.object as? [URL] {
                for url in urls {
                    vm.importDLCFile(at: url)
                }
                AppDelegate.pendingDLCURLs.removeAll()
            }
        }
        .onAppear {
            if !AppDelegate.pendingDLCURLs.isEmpty {
                let pending = AppDelegate.pendingDLCURLs
                AppDelegate.pendingDLCURLs.removeAll()
                for url in pending {
                    vm.importDLCFile(at: url)
                }
            }
        }
    }
}

// MARK: - Sidebar View

private struct SidebarView: View {
    @ObservedObject var vm: ResolverViewModel

    private var activeHosts: [SupportedHost] {
        SupportedHost.allCases
            .filter { $0 != .unknown && vm.count(for: .host($0)) > 0 }
            .sorted { $0.rawValue.localizedCaseInsensitiveCompare($1.rawValue) == .orderedAscending }
    }

    var body: some View {
        List(selection: $vm.selectedFilter) {
            Section("Library") {
                sidebarRow(.all)
                sidebarRow(.resolved)
                sidebarRow(.downloading, accent: .blue)
                sidebarRow(.completed, accent: .green)
                if vm.count(for: .resolving) > 0 {
                    sidebarRow(.resolving)
                }
                if vm.count(for: .failed) > 0 {
                    sidebarRow(.failed, accent: .red)
                }
            }

            if !activeHosts.isEmpty {
                Section("Hosts") {
                    ForEach(activeHosts) { host in
                        sidebarRow(.host(host), accent: host.accentColor)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private func sidebarRow(_ filter: SidebarFilter, accent: Color? = nil) -> some View {
        let count = vm.count(for: filter)
        HStack(spacing: 8) {
            Label {
                Text(filter.title)
            } icon: {
                Image(systemName: filter.symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(accent ?? .accentColor)
            }
            Spacer(minLength: 8)
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 1.5)
        .tag(filter)
    }
}

// MARK: - Top Add Link Bar

private struct AddLinkBarView: View {
    @ObservedObject var vm: ResolverViewModel
    @FocusState private var isFocused: Bool

    private var detectedHost: SupportedHost {
        SupportedHost.detect(from: vm.urlInput)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: detectedHost == .unknown ? "link" : detectedHost.symbolName)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(detectedHost == .unknown ? .secondary : detectedHost.accentColor)
                        .frame(width: 18)

                    TextField("Paste link to download…", text: $vm.urlInput)
                        .textFieldStyle(.plain)
                        .font(.body)
                        .focused($isFocused)
                        .onSubmit {
                            submitURL()
                        }

                    if !vm.urlInput.isEmpty {
                        if detectedHost != .unknown {
                            Text(detectedHost.rawValue)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(detectedHost.accentColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(detectedHost.accentColor.opacity(0.12), in: Capsule())
                        }

                        Button {
                            vm.urlInput = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("Clear link")
                        .accessibilityLabel("Clear link")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.8)
                )

                Button {
                    vm.showPasswordField.toggle()
                } label: {
                    Image(systemName: vm.showPasswordField ? "key.fill" : "key")
                        .font(.system(size: 13))
                        .foregroundStyle(vm.showPasswordField ? Color.accentColor : .secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("Optional password for protected Gofile folders")
                .accessibilityLabel(vm.showPasswordField ? "Hide link password" : "Enter link password")

                Button("Resolve") {
                    submitURL()
                }
                .buttonStyle(.borderedProminent)
                .disabled(vm.urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.return, modifiers: [.command])
            }

            if vm.showPasswordField {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 12))
                    SecureField("Optional folder password (for password-protected Gofile links)", text: $vm.passwordInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .frame(maxWidth: 360)
                    Spacer()
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if !vm.detectedClipboardURLs.isEmpty {
                let hosts = Array(Set(vm.detectedClipboardURLs.map { SupportedHost.detect(from: $0).rawValue })).sorted()
                let count = vm.detectedClipboardURLs.count
                HStack(spacing: 8) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("Clipboard: \(count) \(count == 1 ? "link" : "links") (\(hosts.joined(separator: ", ")))")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button(count == 1 ? "Add" : "Add \(count)") {
                        vm.acceptDetectedClipboardURLs()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button {
                        vm.dismissDetectedClipboardURLs()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss clipboard suggestion")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(.bar)
        .onReceive(NotificationCenter.default.publisher(for: .focusLinkField)) { _ in
            isFocused = true
        }
    }

    private func submitURL() {
        let trimmed = vm.urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        vm.addAndResolveURLs(
            from: trimmed,
            password: vm.passwordInput.isEmpty ? nil : vm.passwordInput
        )
    }
}

// MARK: - Main List Area

private struct MainListAreaView: View {
    @ObservedObject var vm: ResolverViewModel

    var body: some View {
        if vm.filteredItems.isEmpty {
            Group {
                if !vm.items.isEmpty {
                    if !vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if #available(macOS 14.0, *) {
                            ContentUnavailableView.search(text: vm.searchText)
                        } else {
                            VStack(spacing: 8) {
                                Label("No Matching Links", systemImage: "magnifyingglass")
                                    .font(.title3)
                                Text("No items match \"\(vm.searchText)\".")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        if #available(macOS 14.0, *) {
                            ContentUnavailableView("No Links in Selection", systemImage: "tray", description: Text("Try selecting All Links in the sidebar."))
                        } else {
                            Text("No links in this view.")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if #available(macOS 14.0, *) {
                    ContentUnavailableView {
                        Label("No Links Added", systemImage: "link")
                    } description: {
                        Text("Paste or drop links here to resolve direct downloads.")
                    } actions: {
                        Button("Paste Link") {
                            vm.pasteAndResolveFromClipboard()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else {
                    VStack(spacing: 12) {
                        Label("No Links Added", systemImage: "link")
                            .font(.title3)
                        Text("Paste or drop links here to resolve direct downloads.")
                            .foregroundStyle(.secondary)
                        Button("Paste Link") {
                            vm.pasteAndResolveFromClipboard()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let rows = vm.groupedRows
            let flatRows: [FlatListRow] = rows.flatMap { group in
                var result: [FlatListRow] = [.file(group)]
                if vm.isGroupExpanded(group.groupKey) && group.mirrors.count > 1 {
                    for mirror in group.mirrors {
                        result.append(.mirror(mirror: mirror, group: group))
                    }
                }
                return result
            }
            List(selection: $vm.selectedItemIDs) {
                ForEach(flatRows) { entry in
                    switch entry {
                    case .file(let group):
                        ResolvedFileRowView(
                            item: group.primary,
                            mirrors: group.mirrors,
                            groupKey: group.groupKey,
                            vm: vm
                        )
                        .tag(group.primary.id)
                        .contextMenu {
                            rowContextMenu(for: group.primary, mirrors: group.mirrors)
                        }
                    case .mirror(let mirror, let group):
                        MirrorSubRowView(
                            mirror: mirror,
                            primaryItem: group.primary,
                            vm: vm
                        )
                        .padding(.leading, 36)
                        .selectionDisabled(true)
                    }
                }
            }
            .listStyle(.inset)
            .onDeleteCommand {
                let targets = vm.selectedItems.flatMap { vm.mirrors(for: $0) }
                let unique = Array(Dictionary(targets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }).values)
                if !unique.isEmpty {
                    vm.removeItems(unique)
                }
            }
        }
    }

    @ViewBuilder
    private func rowContextMenu(for item: ResolvedFileItem, mirrors: [ResolvedFileItem]) -> some View {
        let multiSelected = vm.selectedItems
        if multiSelected.count > 1 && vm.selectedItemIDs.contains(item.id) {
            Button {
                for target in multiSelected where target.status.isResolved && !target.downloadState.isActive && !target.downloadState.isCompleted {
                    vm.startDownload(for: target)
                }
            } label: {
                Label("Download \(multiSelected.count) Selected Items", systemImage: "arrow.down.circle")
            }

            Button {
                let links = multiSelected.filter { $0.status.isResolved && !$0.directURL.isEmpty }.map(\.directURL)
                if !links.isEmpty {
                    vm.copyToClipboard(links.joined(separator: "\n"), label: "Copied \(links.count) direct links")
                }
            } label: {
                Label("Copy \(multiSelected.count) Direct Links", systemImage: "doc.on.doc")
            }

            Button {
                for target in multiSelected where !target.downloadState.isActive {
                    vm.refreshLink(for: target)
                }
            } label: {
                Label("Refresh \(multiSelected.count) Selected Links", systemImage: "arrow.clockwise")
            }

            Divider()

            Button(role: .destructive) {
                let targets = multiSelected.flatMap { vm.mirrors(for: $0) }
                let unique = Array(Dictionary(targets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }).values)
                vm.removeItems(unique)
            } label: {
                Label("Remove \(multiSelected.count) Selected Items…", systemImage: "trash")
            }
        } else {
            singleRowContextMenu(for: item, mirrors: mirrors)
        }
    }

    @ViewBuilder
    private func singleRowContextMenu(for item: ResolvedFileItem, mirrors: [ResolvedFileItem]) -> some View {
        if item.status.isResolved {
            Button {
                vm.startDownload(for: item)
            } label: {
                Label("Download with aria2c (\(item.effectiveThreads)×)", systemImage: "arrow.down.circle")
            }

            Button {
                vm.copyToClipboard(item.directURL, label: "Copied direct link for \(item.fileName)")
            } label: {
                Label("Copy Direct Link", systemImage: "doc.on.doc")
            }

            if let alt = item.alternateURL {
                Button {
                    vm.copyToClipboard(alt, label: "Copied redirect link")
                } label: {
                    Label("Copy Redirect Link", systemImage: "link")
                }
            }

            Button {
                vm.copyToClipboard(item.curlCommand, label: "Copied curl command")
            } label: {
                Label("Copy curl Command", systemImage: "terminal")
            }

            Button {
                vm.copyToClipboard(item.aria2Command, label: "Copied aria2c Command")
            } label: {
                Label("Copy aria2c Command", systemImage: "bolt.horizontal")
            }

            if let token = item.cookieToken {
                Button {
                    vm.copyToClipboard("accountToken=\(token)", label: "Copied accountToken cookie")
                } label: {
                    Label("Copy Gofile Cookie Header", systemImage: "key")
                }
            }

            Divider()
        }

        Button {
            vm.copyToClipboard(item.sourceURL, label: "Copied original source URL")
        } label: {
            Label("Copy Source URL", systemImage: "arrow.up.right.square")
        }

        Button {
            vm.refreshLink(for: item)
        } label: {
            Label("Refresh Link", systemImage: "arrow.clockwise")
        }
        .disabled(item.downloadState.isActive)

        Divider()

        Button(role: .destructive) {
            vm.removeItems(mirrors.isEmpty ? [item] : mirrors)
        } label: {
            Label("Remove", systemImage: "trash")
        }
    }
}

// MARK: - Single Row View

private struct ResolvedFileRowView: View {
    let item: ResolvedFileItem
    let mirrors: [ResolvedFileItem]
    let groupKey: String
    @ObservedObject var vm: ResolverViewModel
    @State private var isHovered = false

    private var isDone: Bool { item.downloadState.isCompleted }
    private var isExpanded: Bool { vm.isGroupExpanded(groupKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 11) {
                Image(nsImage: item.finderIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 32, height: 32)
                    .opacity(isDone ? 0.55 : 1.0)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(item.fileName)
                        .font(.system(size: 13, weight: isDone ? .regular : .medium))
                        .foregroundStyle(isDone ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    switch item.status {
                    case .queued:
                        Text("Queued…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)

                    case .resolving(let step):
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text(step)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

                    case .resolved:
                        if !item.downloadState.isActive && !item.downloadState.isPaused {
                            HStack(spacing: 5) {
                                if isDone {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.green.opacity(0.75))
                                }

                                Text(item.sizeText)
                                    .font(.system(size: 11.5))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)

                                Text("•")
                                    .foregroundStyle(.quaternary)

                                Text(item.host.rawValue)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)

                                if mirrors.count > 1 {
                                    Text("•")
                                        .foregroundStyle(.quaternary)

                                    Button {
                                        vm.toggleGroupExpanded(groupKey)
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text("\(mirrors.count) mirrors")
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 9, weight: .semibold))
                                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                                        }
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help(isExpanded ? "Collapse mirrors" : "Expand to compare all \(mirrors.count) mirrors")
                                }

                                if !item.archiveEntries.isEmpty {
                                    Text("• \(item.archiveEntries.count) files")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .opacity(isDone ? 0.75 : 1.0)
                        }

                    case .failed(let error):
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                                .font(.system(size: 10.5))
                            Text("\(item.host.rawValue) • \(error)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.red)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 8)

                rowActionButtons
            }

            downloadProgressSection
        }
        .padding(.vertical, 5)
        .frame(minHeight: 44, alignment: .center)
        .fixedSize(horizontal: false, vertical: true)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    @ViewBuilder
    private var rowActionButtons: some View {
        HStack(spacing: 8) {
            if item.status.isResolved {
                switch item.downloadState {
                case .idle:
                    Button {
                        vm.startDownload(for: item)
                    } label: {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 17))
                            .foregroundStyle(isHovered ? .primary : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Download (\(item.effectiveThreads)× threads)")

                case .starting:
                    ProgressView()
                        .controlSize(.small)

                case .downloading:
                    if item.resumability.isResumable {
                        Button {
                            vm.pauseDownload(for: item)
                        } label: {
                            Image(systemName: "pause.circle")
                                .font(.system(size: 16))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Pause download")
                    }

                    Button {
                        vm.cancelDownload(for: item)
                    } label: {
                        Image(systemName: "xmark.circle")
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Cancel download")

                case .paused:
                    Button {
                        vm.resumeDownload(for: item)
                    } label: {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                    .help("Resume download")

                    Button {
                        vm.cancelDownload(for: item)
                    } label: {
                        Image(systemName: "xmark.circle")
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Cancel download")

                case .completed:
                    Button {
                        vm.revealInFinder(for: item)
                    } label: {
                        Image(systemName: "magnifyingglass.circle")
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Show in Finder")

                case .failed:
                    Button {
                        vm.refreshLink(for: item, autoResume: true)
                    } label: {
                        Image(systemName: "arrow.clockwise.circle")
                            .font(.system(size: 16.5))
                            .foregroundStyle(.blue)
                    }
                    .buttonStyle(.plain)
                    .help("Refresh session & retry download")
                }

                Menu {
                    if !item.downloadState.isActive {
                        Button("Download (\(item.effectiveThreads)× threads)") {
                            vm.startDownload(for: item)
                        }
                        Button("Refresh Link") {
                            vm.refreshLink(for: item)
                        }
                    }
                    Button("Show in Finder") {
                        vm.revealInFinder(for: item)
                    }
                    Divider()
                    Button("Copy Direct Link") {
                        vm.copyToClipboard(item.directURL, label: "Copied direct link")
                    }
                    Button("Copy curl Command") {
                        vm.copyToClipboard(item.curlCommand, label: "Copied curl command")
                    }
                    Button("Copy aria2c Command") {
                        vm.copyToClipboard(item.aria2Command, label: "Copied aria2c command")
                    }
                    if let tok = item.cookieToken {
                        Button("Copy Cookie (accountToken=\(tok))") {
                            vm.copyToClipboard("accountToken=\(tok)", label: "Copied Gofile cookie")
                        }
                    }
                    if !item.archiveEntries.isEmpty {
                        Divider()
                        Button("Copy All \(item.archiveEntries.count) Archive Links") {
                            let all = item.archiveEntries.map(\.directURL).joined(separator: "\n")
                            vm.copyToClipboard(all, label: "Copied \(item.archiveEntries.count) archive links")
                        }
                    }
                    Divider()
                    Button(role: .destructive) {
                        vm.removeItems(mirrors.isEmpty ? [item] : mirrors)
                    } label: {
                        Label("Remove…", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .opacity(isHovered ? 1 : 0)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 20, height: 20)
                .help("More Actions")
                .accessibilityLabel("More Actions")
            } else if item.status.isFailed {
                Button("Retry") {
                    vm.retryItem(item)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var downloadProgressSection: some View {
        switch item.downloadState {
        case .idle, .starting, .completed:
            EmptyView()

        case .downloading(_, let completed, let total, let speed, _):
            VStack(alignment: .leading, spacing: 3) {
                if total > 0 {
                    ProgressView(value: Double(completed), total: Double(total))
                        .progressViewStyle(.linear)
                        .tint(.blue)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }

                HStack(spacing: 6) {
                    let completedStr = ByteCountFormatter.string(fromByteCount: completed, countStyle: .file)
                    let totalStr = total > 0 ? ByteCountFormatter.string(fromByteCount: total, countStyle: .file) : item.sizeText
                    let pct = total > 0 ? String(format: " (%.1f%%)", (Double(completed) / Double(total)) * 100.0) : ""
                    let speedStr = "\(ByteCountFormatter.string(fromByteCount: speed, countStyle: .file))/s"
                    Text("\(completedStr) of \(totalStr)\(pct) — \(speedStr)")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    Spacer()

                    if speed > 0 && total > completed {
                        let remainingSecs = Int((total - completed) / speed)
                        Text("\(formatETA(remainingSecs)) left")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.leading, 43)
            .padding(.top, 2)

        case .paused(_, let completed, let total):
            VStack(alignment: .leading, spacing: 3) {
                if total > 0 {
                    ProgressView(value: Double(completed), total: Double(total))
                        .progressViewStyle(.linear)
                        .tint(.orange)
                }
                HStack(spacing: 6) {
                    let completedStr = ByteCountFormatter.string(fromByteCount: completed, countStyle: .file)
                    let totalStr = total > 0 ? ByteCountFormatter.string(fromByteCount: total, countStyle: .file) : item.sizeText
                    Text("Paused — \(completedStr) of \(totalStr)")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .padding(.leading, 43)
            .padding(.top, 2)

        case .failed(_, let err):
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(.system(size: 10.5))
                Text("Download failed: \(err)")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.leading, 43)
        }
    }

    private func formatETA(_ seconds: Int) -> String {
        if seconds < 60 {
            return "\(seconds)s"
        } else if seconds < 3600 {
            return String(format: "%dm %02ds", seconds / 60, seconds % 60)
        } else {
            return String(format: "%dh %02dm", seconds / 3600, (seconds % 3600) / 60)
        }
    }
}

private struct MirrorSubRowView: View {
    let mirror: ResolvedFileItem
    let primaryItem: ResolvedFileItem
    @ObservedObject var vm: ResolverViewModel

    private var isSelectedMirror: Bool { mirror.id == primaryItem.id }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isSelectedMirror ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 13))
                .foregroundStyle(isSelectedMirror ? Color.blue : Color.secondary.opacity(0.5))

            Image(systemName: mirror.host.symbolName)
                .font(.system(size: 11))
                .foregroundStyle(mirror.host.accentColor)
                .frame(width: 14)

            Text(mirror.host.rawValue)
                .font(.system(size: 12, weight: isSelectedMirror ? .semibold : .regular))
                .foregroundStyle(isSelectedMirror ? .primary : .secondary)
                .frame(width: 105, alignment: .leading)

            if mirror.status.isResolved {
                Text(mirror.resumability.badgeTitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(mirror.resumability.badgeColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(mirror.resumability.badgeColor.opacity(0.12), in: Capsule())
                    .help(mirror.resumability.detailedDescription)
            } else if case .resolving = mirror.status {
                HStack(spacing: 4) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Resolving…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            } else if case .failed = mirror.status {
                Text("Failed")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.red.opacity(0.12), in: Capsule())
            }

            Spacer()

            if mirror.status.isFailed {
                Button("Retry") {
                    vm.retryItem(mirror)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if mirror.status.isResolved {
                vm.selectMirror(mirror, replacing: primaryItem)
            }
        }
        .padding(.vertical, 2)
    }
}

private enum FlatListRow: Identifiable {
    case file(GroupedFileRow)
    case mirror(mirror: ResolvedFileItem, group: GroupedFileRow)

    var id: String {
        switch self {
        case .file(let group):
            let statusTag: String
            switch group.primary.status {
            case .queued: statusTag = "q"
            case .resolving: statusTag = "w"
            case .resolved: statusTag = "r"
            case .failed: statusTag = "f"
            }
            return "file-\(group.groupKey)-\(statusTag)-\(group.primary.downloadState.layoutPhase)"
        case .mirror(let mirror, let group):
            return "mirror-\(group.groupKey)-\(mirror.id.uuidString)"
        }
    }
}

// MARK: - Right Inspector View

private struct FileDetailInspectorView: View {
    @ObservedObject var vm: ResolverViewModel
    @ObservedObject var solver: WebKitSolver

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                let multiSelected = vm.selectedItems
                if multiSelected.count > 1 {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.on.doc.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(.blue)
                                .frame(width: 44, height: 44)

                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(multiSelected.count) Items Selected")
                                    .font(.system(size: 14, weight: .semibold))
                                let totalBytes = multiSelected.compactMap(\.sizeBytes).reduce(0, +)
                                if totalBytes > 0 {
                                    Text("Total: \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))")
                                        .font(.system(size: 12))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Divider()

                        VStack(spacing: 8) {
                            Button {
                                for target in multiSelected where target.status.isResolved && !target.downloadState.isActive && !target.downloadState.isCompleted {
                                    vm.startDownload(for: target)
                                }
                            } label: {
                                Label("Download Selected", systemImage: "arrow.down.circle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                for target in multiSelected where !target.downloadState.isActive {
                                    vm.refreshLink(for: target)
                                }
                            } label: {
                                Label("Refresh Selected Links", systemImage: "arrow.clockwise")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button(role: .destructive) {
                                vm.removeItems(multiSelected)
                            } label: {
                                Label("Remove \(multiSelected.count) Selected…", systemImage: "trash")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                } else if let item = vm.selectedItem {
                    // Finder "Get Info"-style Header
                    HStack(alignment: .top, spacing: 12) {
                        Image(nsImage: item.finderIcon)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 44, height: 44)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.fileName)
                                .font(.system(size: 13.5, weight: .semibold))
                                .lineLimit(nil)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                            Text("\(item.sizeText) • \(item.host.rawValue)")
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }

                    if item.status.isResolved {
                        // Primary Action Controls
                        HStack(spacing: 8) {
                            switch item.downloadState {
                            case .idle:
                                Button {
                                    vm.startDownload(for: item)
                                } label: {
                                    Label("Download", systemImage: "arrow.down.circle.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.blue)

                                Button {
                                    vm.refreshLink(for: item)
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                }
                                .buttonStyle(.bordered)
                                .help("Refresh link & session")

                            case .failed:
                                Button {
                                    vm.refreshLink(for: item, autoResume: true)
                                } label: {
                                    Label("Refresh & Retry", systemImage: "arrow.clockwise")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.blue)

                            case .starting:
                                HStack {
                                    ProgressView().controlSize(.small)
                                    Text("Starting download…")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }

                            case .downloading(_, let completed, let total, let speed, let conn):
                                VStack(alignment: .leading, spacing: 6) {
                                    if total > 0 {
                                        ProgressView(value: Double(completed), total: Double(total))
                                            .tint(.blue)
                                    }
                                    HStack {
                                        Text("\(ByteCountFormatter.string(fromByteCount: speed, countStyle: .file))/s • \(conn) threads")
                                            .font(.system(size: 11.5))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        if item.resumability.isResumable {
                                            Button("Pause") { vm.pauseDownload(for: item) }
                                                .buttonStyle(.bordered)
                                                .controlSize(.small)
                                        }
                                        Button("Cancel") { vm.cancelDownload(for: item) }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                    }
                                }

                            case .paused:
                                Button {
                                    vm.resumeDownload(for: item)
                                } label: {
                                    Label("Resume", systemImage: "play.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.orange)

                                Button {
                                    vm.refreshLink(for: item)
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                }
                                .buttonStyle(.bordered)
                                .help("Refresh expired session link before resuming")

                                Button("Cancel") {
                                    vm.cancelDownload(for: item)
                                }
                                .buttonStyle(.bordered)

                            case .completed:
                                Button {
                                    vm.revealInFinder(for: item)
                                } label: {
                                    Label("Show in Finder", systemImage: "folder.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                            }
                        }

                        Divider()

                        // Finder-style Key-Value Metadata
                        let itemMirrors = vm.mirrors(for: item)
                        VStack(alignment: .leading, spacing: 8) {
                            if itemMirrors.count > 1 {
                                HStack {
                                    Text("Mirror")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 72, alignment: .trailing)
                                    Menu {
                                        ForEach(itemMirrors) { m in
                                            Button {
                                                vm.selectMirror(m, replacing: item)
                                            } label: {
                                                if m.id == item.id {
                                                    Label("\(m.host.rawValue) (Active)", systemImage: "checkmark")
                                                } else if m.status.isFailed {
                                                    Text("\(m.host.rawValue) (Failed)")
                                                } else {
                                                    Text(m.host.rawValue)
                                                }
                                            }
                                        }
                                    } label: {
                                        Text("\(item.host.rawValue) (\(itemMirrors.count) sources)")
                                            .font(.system(size: 11.5))
                                    }
                                    .menuStyle(.borderlessButton)
                                    .fixedSize()
                                    Spacer()
                                }
                            } else {
                                InspectorInfoRow(label: "Host", value: item.host.rawValue)
                            }

                            InspectorInfoRow(label: "Size", value: item.sizeText)
                            let pooledCount = Aria2DownloadManager.poolableURIs(primary: item, mirrors: vm.mirrors(for: item)).count
                            InspectorInfoRow(
                                label: "Streams",
                                value: item.resumability.isResumable
                                    ? (pooledCount > 1 ? "\(item.effectiveThreads)× Resumable (\(pooledCount) mirrors pooled)" : "\(item.effectiveThreads)× Resumable")
                                    : "Single-Stream"
                            )
                            InspectorInfoRow(label: "Folder", value: vm.downloadDirectory.lastPathComponent)
                            if let md5 = item.md5Hash {
                                let labelSuffix: String = switch item.checksumStatus {
                                case .verifying: " (Verifying…)"
                                case .verified: " ✓ Verified"
                                case .mismatch(_, let actual): " ✕ Mismatch (\(actual.prefix(8)))"
                                case nil: ""
                                }
                                InspectorInfoRow(label: "Checksum", value: md5 + labelSuffix)
                            }
                            InspectorInfoRow(label: "Direct URL", value: item.directURL, lineLimit: 2)
                            InspectorInfoRow(label: "Source", value: item.sourceURL, lineLimit: 2)
                        }

                        Divider()

                        // Compact Copy Actions
                        HStack(spacing: 6) {
                            Button("Copy Link") {
                                vm.copyToClipboard(item.directURL, label: "Copied direct link")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("Copy aria2c") {
                                vm.copyToClipboard(item.aria2Command, label: "Copied aria2c command")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("Copy curl") {
                                vm.copyToClipboard(item.curlCommand, label: "Copied curl command")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            if let tok = item.cookieToken {
                                Button("Cookie") {
                                    vm.copyToClipboard("accountToken=\(tok)", label: "Copied accountToken cookie")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        if !item.archiveEntries.isEmpty {
                            Divider()
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Archive Contents (\(item.archiveEntries.count))")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Copy All") {
                                        let all = item.archiveEntries.map(\.directURL).joined(separator: "\n")
                                        vm.copyToClipboard(all, label: "Copied all \(item.archiveEntries.count) archive links")
                                    }
                                    .buttonStyle(.link)
                                    .font(.system(size: 11.5, weight: .medium))
                                }

                                VStack(spacing: 4) {
                                    ForEach(item.archiveEntries) { entry in
                                        HStack(spacing: 8) {
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(entry.shortName)
                                                    .font(.system(size: 11.5, weight: .medium))
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                                Text(entry.formattedSize)
                                                    .font(.system(size: 10.5))
                                                    .monospacedDigit()
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Button {
                                                vm.downloadArchiveEntry(entry, parent: item)
                                            } label: {
                                                Image(systemName: "arrow.down.circle")
                                                    .font(.system(size: 12))
                                            }
                                            .buttonStyle(.borderless)
                                            .help("Download \(entry.shortName)")

                                            Button {
                                                vm.copyToClipboard(entry.directURL, label: "Copied \(entry.shortName)")
                                            } label: {
                                                Image(systemName: "doc.on.doc")
                                                    .font(.system(size: 11))
                                            }
                                            .buttonStyle(.borderless)
                                            .help("Copy direct link for \(entry.shortName)")
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                }
                            }
                        }
                    } else if case .resolving(let step) = item.status {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text(step)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    } else if case .failed(let err) = item.status {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Resolution Failed", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(err)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Button("Retry Now") {
                                vm.retryItem(item)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        Divider()
                        InspectorInfoRow(label: "Source", value: item.sourceURL, lineLimit: 3)
                    }
                } else {
                    Group {
                        if #available(macOS 14.0, *) {
                            ContentUnavailableView(
                                "No Selection",
                                systemImage: "sidebar.right",
                                description: Text("Select a link to inspect its resumability, direct URL, aria2c controls, and archive contents.")
                            )
                        } else {
                            VStack(spacing: 12) {
                                Label("No Selection", systemImage: "sidebar.right")
                                    .font(.title3)
                                Text("Select a link to inspect its resumability, direct URL, aria2c controls, and archive contents.")
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                        }
                    }
                    .padding(.top, 40)
                }
            }
            .padding(16)
        }
    }
}

private struct InspectorInfoRow: View {
    let label: String
    let value: String
    var lineLimit: Int? = 1

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)

            Text(value)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
                .lineLimit(lineLimit)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
