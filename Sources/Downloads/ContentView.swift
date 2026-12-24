import DownloadsCore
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

    private struct LossyDecodableItem: Decodable {
        let item: ResolvedFileItem?

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            item = try? container.decode(ResolvedFileItem.self)
        }
    }

    private func loadLibrary() {
        guard let data = try? Data(contentsOf: Self.libraryFileURL) else {
            return
        }
        let decoder = JSONDecoder()
        var loaded: [ResolvedFileItem]
        if let direct = try? decoder.decode([ResolvedFileItem].self, from: data) {
            loaded = direct
        } else if let lossy = try? decoder.decode([LossyDecodableItem].self, from: data) {
            loaded = lossy.compactMap(\.item)
        } else {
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
            if let group = groupedRows.first(where: { $0.primary.id == id || $0.mirrors.contains(where: { $0.id == id }) }) {
                return group.primary
            }
            return filteredItems.first(where: { $0.id == id })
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
            if let active = group.first(where: { $0.downloadState.isActive || $0.downloadState.isPaused }) {
                primary = active
            } else if let prefID = preferredMirrorIDs[key], let pref = group.first(where: { $0.id == prefID }) {
                primary = pref
            } else if let completed = group.first(where: { $0.downloadState.isCompleted }) {
                primary = completed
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
        if selectedItemIDs.contains(current.id) || selectedItemIDs.isEmpty {
            selectedItemIDs = [mirror.id]
        } else {
            let groupIDs = Set(mirrors(for: mirror).map(\.id))
            if !selectedItemIDs.isDisjoint(with: groupIDs) {
                selectedItemIDs.subtract(groupIDs)
                selectedItemIDs.insert(mirror.id)
            }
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
                trashAfterExtract: AppSettings.shared.trashArchivesAfterExtract,
                handoffToArchiveApp: AppSettings.shared.autoExtractViaArchiveApp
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
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    AddLinkBarView(vm: vm)
                    Divider()
                    MainListAreaView(vm: vm)
                    Divider()
                    StatusBarView(vm: vm)
                }

                if let banner = vm.statusBannerText {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(banner)
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .adaptiveGlassSurface(in: Capsule())
                    .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
                    .padding(.bottom, 44)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .inspector(isPresented: $vm.showInspector) {
                FileDetailInspectorView(vm: vm, solver: solver)
                    .inspectorColumnWidth(min: 285, ideal: 330, max: 430)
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
            .searchable(text: $vm.searchText, placement: .toolbar, prompt: "Search")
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

                ToolbarItem(placement: .primaryAction) {
                    Button {
                        vm.showInspector.toggle()
                    } label: {
                        Label("Inspector", systemImage: "sidebar.right")
                    }
                    .help("Toggle File Inspector")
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

    private var hasInput: Bool {
        !vm.urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: detectedHost == .unknown ? "link" : detectedHost.symbolName)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(detectedHost == .unknown ? .secondary : detectedHost.accentColor)
                    .frame(width: 16)

                TextField("Paste link to download…", text: $vm.urlInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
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

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        vm.showPasswordField.toggle()
                    }
                } label: {
                    Image(systemName: vm.showPasswordField ? "key.fill" : "key")
                        .font(.system(size: 12))
                        .foregroundStyle(vm.showPasswordField ? Color.accentColor : .secondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("Optional password for protected Gofile folders")
                .accessibilityLabel(vm.showPasswordField ? "Hide link password" : "Enter link password")

                if hasInput {
                    Button("Resolve") {
                        submitURL()
                    }
                    .adaptiveProminentButtonStyle()
                    .controlSize(.small)
                    .keyboardShortcut(.return, modifiers: [.command])
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, hasInput ? 6 : 8)
            .padding(.vertical, 6)
            .background(
                Color(nsColor: .textBackgroundColor).opacity(0.75),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.accentColor.opacity(0.65) : Color(nsColor: .separatorColor).opacity(0.55),
                        lineWidth: isFocused ? 1.5 : 0.75
                    )
            )
            .animation(.easeInOut(duration: 0.15), value: hasInput)

            if vm.showPasswordField {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 11.5))
                    SecureField("Optional folder password (for password-protected Gofile links)", text: $vm.passwordInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .frame(maxWidth: 380)
                    Spacer()
                }
                .padding(.horizontal, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if !vm.detectedClipboardURLs.isEmpty {
                let hosts = Array(Set(vm.detectedClipboardURLs.map { SupportedHost.detect(from: $0).rawValue })).sorted()
                let count = vm.detectedClipboardURLs.count
                HStack(spacing: 8) {
                    Image(systemName: "doc.on.clipboard.fill")
                        .font(.system(size: 11.5))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.accentColor)
                    Text("Clipboard: \(count) \(count == 1 ? "link" : "links")")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !hosts.isEmpty {
                        Text(hosts.joined(separator: ", "))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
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
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss clipboard suggestion")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Color.accentColor.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.2), lineWidth: 0.75)
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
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

// MARK: - Bottom Finder-Style Status Bar

private struct StatusBarView: View {
    @ObservedObject var vm: ResolverViewModel

    private var summaryText: String {
        let groups = vm.groupedRows
        let totalCount = groups.count
        let doneCount = groups.filter { $0.primary.downloadState.isCompleted }.count
        let totalBytes = groups.compactMap(\.primary.sizeBytes).reduce(0, +)
        var parts: [String] = ["\(totalCount) \(totalCount == 1 ? "item" : "items")"]
        if doneCount > 0 {
            parts.append("\(doneCount) downloaded")
        }
        if totalBytes > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
        }
        return parts.joined(separator: "  ·  ")
    }

    private var activeSpeedBytesPerSec: Int64 {
        vm.items.reduce(0) { sum, item in
            if case .downloading(_, _, _, let speed, _) = item.downloadState {
                return sum + speed
            }
            return sum
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(summaryText)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if activeSpeedBytesPerSec > 0 {
                Text("•  \(ByteCountFormatter.string(fromByteCount: activeSpeedBytesPerSec, countStyle: .file))/s")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.blue)
            }

            Spacer()

            Button {
                vm.chooseDownloadDirectory()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.system(size: 10.5))
                    Text(vm.downloadDirectory.lastPathComponent)
                        .font(.system(size: 11))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Change download folder (\(vm.downloadDirectory.path))")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(.bar)
    }
}

// MARK: - Main List Area

private struct MainListAreaView: View {
    @ObservedObject var vm: ResolverViewModel

    var body: some View {
        if vm.filteredItems.isEmpty {
            Group {
                if vm.items.isEmpty {
                    ContentUnavailableView {
                        Label("No Links", systemImage: "link")
                    } description: {
                        Text("Paste or drop links to get started.")
                    } actions: {
                        Button("Paste Link") {
                            vm.pasteAndResolveFromClipboard()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else if !vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ContentUnavailableView.search(text: vm.searchText)
                } else {
                    ContentUnavailableView("No Links Here", systemImage: "tray")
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
                        .padding(.leading, 43)
                        .padding(.trailing, 4)
                        .selectionDisabled(true)
                        .listRowSeparator(.hidden)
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
        if let sourceURL = URL(string: item.sourceURL) {
            Button {
                NSWorkspace.shared.open(sourceURL)
            } label: {
                Label("Open in Default Browser", systemImage: "safari")
            }
        }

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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(nsImage: item.finderIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 34, height: 34)
                    .opacity(isDone ? 0.55 : 1.0)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.fileName)
                        .font(.system(size: 13.5, weight: isDone ? .regular : .medium))
                        .foregroundStyle(isDone ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    switch item.status {
                    case .queued:
                        Text("Queued…")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)

                    case .resolving(let step):
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text(step)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }

                    case .resolved:
                        if !item.downloadState.isActive && !item.downloadState.isPaused {
                            HStack(spacing: 5) {
                                if isDone {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.green.opacity(0.8))
                                }

                                Text(item.sizeText)
                                    .font(.system(size: 12))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)

                                Text("·")
                                    .foregroundStyle(.quaternary)

                                Text(item.host.rawValue)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)

                                if !item.archiveEntries.isEmpty {
                                    Text("·")
                                        .foregroundStyle(.quaternary)
                                    Text("\(item.archiveEntries.count) files")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .opacity(isDone ? 0.78 : 1.0)
                        }

                    case .failed(let error):
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                                .font(.system(size: 10.5))
                            Text("\(item.host.rawValue) · \(error)")
                                .font(.system(size: 12))
                                .foregroundStyle(.red)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 10)

                if mirrors.count > 1 {
                    let pooledCount = Aria2DownloadManager.poolableURIs(primary: item, mirrors: mirrors).count
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            vm.toggleGroupExpanded(groupKey)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if pooledCount > 1 {
                                Image(systemName: "arrow.triangle.branch")
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            Text(pooledCount > 1 ? "\(pooledCount)× mirrors" : "\(mirrors.count) mirrors")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8.5, weight: .bold))
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        }
                        .foregroundStyle(isExpanded ? Color.accentColor : (pooledCount > 1 ? .green : .secondary))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            (isExpanded ? Color.accentColor.opacity(0.11) : (pooledCount > 1 ? Color.green.opacity(0.10) : Color.primary.opacity(0.04))),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .help(pooledCount > 1
                          ? "Simultaneously pools \(pooledCount) compatible mirrors in aria2c. Click to inspect."
                          : (isExpanded ? "Collapse mirrors" : "Compare and select from \(mirrors.count) mirrors"))
                }

                rowActionButtons
            }

            downloadProgressSection
        }
        .padding(.vertical, 7)
        .frame(minHeight: 48, alignment: .center)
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
                            .font(.system(size: 16.5))
                            .foregroundStyle(isHovered ? Color.primary : Color.secondary.opacity(0.55))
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
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 20, height: 20)
                .opacity(isHovered ? 1 : 0)
                .allowsHitTesting(isHovered)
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
    @State private var isHovered = false

    private var isSelectedMirror: Bool { mirror.id == primaryItem.id }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isSelectedMirror ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 13))
                .foregroundStyle(isSelectedMirror ? Color.accentColor : Color.secondary.opacity(0.45))
                .frame(width: 16)

            Image(systemName: mirror.host.symbolName)
                .font(.system(size: 12))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(mirror.host.accentColor)
                .frame(width: 16)

            Text(mirror.host.rawValue)
                .font(.system(size: 12.5, weight: isSelectedMirror ? .semibold : .regular))
                .foregroundStyle(isSelectedMirror ? .primary : .secondary)
                .lineLimit(1)

            if isSelectedMirror {
                Text("Active")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if mirror.status.isResolved {
                CapabilityTag(capability: mirror.resumability, compact: true)
                    .frame(width: 108, alignment: .trailing)
            } else if case .resolving = mirror.status {
                HStack(spacing: 4) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Resolving…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 108, alignment: .trailing)
            } else if case .failed = mirror.status {
                HStack(spacing: 6) {
                    Text("Failed")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.red)
                    Button("Retry") {
                        vm.retryItem(mirror)
                    }
                    .adaptiveSecondaryButtonStyle()
                    .controlSize(.mini)
                }
                .frame(width: 108, alignment: .trailing)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelectedMirror ? Color.accentColor.opacity(0.09) : (isHovered ? Color.primary.opacity(0.04) : .clear))
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture {
            if mirror.status.isResolved {
                withAnimation(.easeInOut(duration: 0.16)) {
                    vm.selectMirror(mirror, replacing: primaryItem)
                }
            }
        }
        .padding(.vertical, 1)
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

    private static let addedFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                let multiSelected = vm.selectedItems
                if multiSelected.count > 1 {
                    multiSelectionInspector(multiSelected)
                } else if let item = vm.selectedItem {
                    singleItemInspector(item)
                } else {
                    ContentUnavailableView(
                        "No Selection",
                        systemImage: "sidebar.right",
                        description: Text("Select a link to inspect details, mirrors, and actions.")
                    )
                    .padding(.top, 56)
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private func multiSelectionInspector(_ multiSelected: [ResolvedFileItem]) -> some View {
        let totalBytes = multiSelected.compactMap(\.sizeBytes).reduce(0, +)
        let readyCount = multiSelected.filter { $0.status.isResolved && !$0.downloadState.isActive && !$0.downloadState.isCompleted }.count
        let completedCount = multiSelected.filter { $0.downloadState.isCompleted }.count

        VStack(spacing: 10) {
            Image(systemName: "doc.on.doc.fill")
                .font(.system(size: 34))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.accentColor)
                .frame(height: 52)

            Text("\(multiSelected.count) Items Selected")
                .font(.system(size: 14, weight: .semibold))

            HStack(spacing: 8) {
                if totalBytes > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if completedCount > 0 {
                    StatusPill(title: "\(completedCount) Done", symbol: "checkmark.circle.fill", color: .green)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)

        VStack(spacing: 8) {
            if readyCount > 0 {
                Button {
                    for target in multiSelected where target.status.isResolved && !target.downloadState.isActive && !target.downloadState.isCompleted {
                        vm.startDownload(for: target)
                    }
                } label: {
                    Label("Download \(readyCount) Ready", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .adaptiveProminentButtonStyle()
            }

            Button {
                for target in multiSelected where !target.downloadState.isActive {
                    vm.refreshLink(for: target)
                }
            } label: {
                Label("Refresh Selected Links", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity)
            }
            .adaptiveSecondaryButtonStyle()

            Button {
                let links = multiSelected.filter { $0.status.isResolved && !$0.directURL.isEmpty }.map(\.directURL)
                if !links.isEmpty {
                    vm.copyToClipboard(links.joined(separator: "\n"), label: "Copied \(links.count) direct links")
                }
            } label: {
                Label("Copy Direct Links", systemImage: "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }
            .adaptiveSecondaryButtonStyle()

            Button(role: .destructive) {
                vm.removeItems(multiSelected)
            } label: {
                Label("Remove \(multiSelected.count) Selected…", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .adaptiveSecondaryButtonStyle()
        }
        .inspectorCard()
    }

    @ViewBuilder
    private func singleItemInspector(_ item: ResolvedFileItem) -> some View {
        let itemMirrors = vm.mirrors(for: item)

        // Finder / Photos-style Centered Hero Header
        VStack(spacing: 8) {
            Image(nsImage: item.finderIcon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 64, height: 64)
                .shadow(color: .black.opacity(0.22), radius: 8, y: 4)

            Text(item.fileName)
                .font(.system(size: 13.5, weight: .semibold))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)

            Text("\(item.sizeText)  ·  \(item.fileKindDescription)")
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)

            statusBadge(for: item)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .padding(.bottom, 2)

        if item.status.isResolved {
            // Primary Action Row
            primaryActions(for: item)

            // Interactive Mirrors Card (makes mirror selection obvious & visual)
            if itemMirrors.count > 1 {
                mirrorsCard(item: item, mirrors: itemMirrors)
            }

            // Details Card
            VStack(alignment: .leading, spacing: 9) {
                sectionHeader("Details")

                InspectorInfoRow(label: "Host", value: item.host.rawValue)
                InspectorInfoRow(label: "Size", value: item.sizeText)
                let pooledCount = Aria2DownloadManager.poolableURIs(primary: item, mirrors: itemMirrors).count
                InspectorInfoRow(
                    label: "Streams",
                    value: item.resumability.isResumable
                        ? (pooledCount > 1 ? "\(item.effectiveThreads)× (\(pooledCount) mirrors pooled)" : "\(item.effectiveThreads)× Resumable")
                        : "1× Single-Stream"
                )

                HStack(alignment: .center, spacing: 8) {
                    Text("Save To")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 64, alignment: .trailing)

                    Button {
                        vm.chooseDownloadDirectory()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            Text(vm.downloadDirectory.lastPathComponent)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Change download folder (\(vm.downloadDirectory.path))")

                    Spacer(minLength: 0)
                }

                InspectorInfoRow(label: "Added", value: Self.addedFormatter.string(from: item.addedAt))

                if let md5 = item.md5Hash {
                    HStack(alignment: .top, spacing: 8) {
                        Text("Checksum")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 64, alignment: .trailing)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(md5)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)

                            switch item.checksumStatus {
                            case .verifying:
                                Label("Verifying…", systemImage: "hourglass")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            case .verified:
                                Label("Verified", systemImage: "checkmark.seal.fill")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.green)
                            case .mismatch(_, let actual):
                                Label("Mismatch (\(actual.prefix(8)))", systemImage: "xmark.seal.fill")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.red)
                            case nil:
                                EmptyView()
                            }
                        }
                        Spacer(minLength: 0)
                        copyIconButton(md5, label: "Copied checksum", help: "Copy checksum")
                    }
                }
            }
            .inspectorCard()

            // Links & CLI Commands Card
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader("Links")

                copyableURLRow(label: "Direct", value: item.directURL, copyLabel: "Copied direct link")
                copyableURLRow(
                    label: "Source",
                    value: item.sourceURL,
                    copyLabel: "Copied source URL",
                    openURL: URL(string: item.sourceURL)
                )

                HStack(spacing: 8) {
                    commandButton("Copy Link", systemImage: "doc.on.doc") {
                        vm.copyToClipboard(item.directURL, label: "Copied direct link")
                    }

                    Menu {
                        Button {
                            vm.copyToClipboard(item.aria2Command, label: "Copied aria2c command")
                        } label: {
                            Label("Copy aria2c Command", systemImage: "bolt.horizontal")
                        }
                        Button {
                            vm.copyToClipboard(item.curlCommand, label: "Copied curl command")
                        } label: {
                            Label("Copy curl Command", systemImage: "terminal")
                        }
                        if let tok = item.cookieToken {
                            Divider()
                            Button {
                                vm.copyToClipboard("accountToken=\(tok)", label: "Copied accountToken cookie")
                            } label: {
                                Label("Copy Gofile Cookie", systemImage: "key")
                            }
                        }
                    } label: {
                        Label("CLI Command", systemImage: "terminal")
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(maxWidth: .infinity)
                    }
                    .adaptiveSecondaryButtonStyle()
                    .controlSize(.small)
                }
                .padding(.top, 2)
            }
            .inspectorCard()

            // Archive Contents Card
            if !item.archiveEntries.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        sectionHeader("Archive Contents (\(item.archiveEntries.count))")
                        Spacer()
                        Button("Copy All") {
                            let all = item.archiveEntries.map(\.directURL).joined(separator: "\n")
                            vm.copyToClipboard(all, label: "Copied all \(item.archiveEntries.count) archive links")
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 11, weight: .medium))
                    }

                    VStack(spacing: 4) {
                        ForEach(item.archiveEntries) { entry in
                            HStack(spacing: 8) {
                                Image(systemName: "doc")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 14)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(entry.shortName)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(entry.formattedSize)
                                        .font(.system(size: 10))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Button {
                                    vm.downloadArchiveEntry(entry, parent: item)
                                } label: {
                                    Image(systemName: "arrow.down.circle")
                                        .font(.system(size: 12.5))
                                }
                                .buttonStyle(.borderless)
                                .help("Download \(entry.shortName)")

                                copyIconButton(entry.directURL, label: "Copied \(entry.shortName)", help: "Copy direct link for \(entry.shortName)")
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                }
                .inspectorCard()
            }
        } else if case .resolving(let step) = item.status {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(step)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .inspectorCard()
        } else if case .failed(let err) = item.status {
            VStack(alignment: .leading, spacing: 10) {
                Label("Resolution Failed", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(err)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Button("Retry Now") {
                    vm.retryItem(item)
                }
                .adaptiveProminentButtonStyle()
                .controlSize(.small)
                Divider()
                copyableURLRow(label: "Source", value: item.sourceURL, copyLabel: "Copied source URL")
            }
            .inspectorCard()
        }
    }

    @ViewBuilder
    private func statusBadge(for item: ResolvedFileItem) -> some View {
        switch item.status {
        case .queued:
            StatusPill(title: "Queued", symbol: "clock.fill", color: .secondary)
        case .resolving:
            StatusPill(title: "Resolving", symbol: "arrow.triangle.2.circlepath", color: .blue)
        case .failed:
            StatusPill(title: "Failed", symbol: "exclamationmark.triangle.fill", color: .red)
        case .resolved:
            switch item.downloadState {
            case .completed:
                StatusPill(title: "Downloaded", symbol: "checkmark.circle.fill", color: .green)
            case .downloading:
                StatusPill(title: "Downloading", symbol: "arrow.down.circle.fill", color: .blue)
            case .paused:
                StatusPill(title: "Paused", symbol: "pause.circle.fill", color: .orange)
            case .starting:
                StatusPill(title: "Starting…", symbol: "hourglass", color: .blue)
            case .failed:
                StatusPill(title: "Download Failed", symbol: "exclamationmark.circle.fill", color: .red)
            case .idle:
                StatusPill(title: "Ready", symbol: "link.circle.fill", color: .blue)
            }
        }
    }

    @ViewBuilder
    private func primaryActions(for item: ResolvedFileItem) -> some View {
        switch item.downloadState {
        case .idle:
            HStack(spacing: 8) {
                Button {
                    vm.startDownload(for: item)
                } label: {
                    Label("Download", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .adaptiveProminentButtonStyle()
                .tint(.accentColor)

                Button {
                    vm.refreshLink(for: item)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .adaptiveSecondaryButtonStyle()
                .help("Refresh link & session")
            }

        case .failed:
            Button {
                vm.refreshLink(for: item, autoResume: true)
            } label: {
                Label("Refresh & Retry", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity)
            }
            .adaptiveProminentButtonStyle()

        case .starting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Starting download…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .inspectorCard(padding: 10)

        case .downloading(_, let completed, let total, let speed, let conn):
            VStack(alignment: .leading, spacing: 8) {
                if total > 0 {
                    ProgressView(value: Double(completed), total: Double(total))
                        .tint(.blue)
                } else {
                    ProgressView()
                }
                HStack {
                    Text("\(ByteCountFormatter.string(fromByteCount: speed, countStyle: .file))/s  ·  \(conn)×")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer()
                    if item.resumability.isResumable {
                        Button("Pause") { vm.pauseDownload(for: item) }
                            .adaptiveSecondaryButtonStyle()
                            .controlSize(.small)
                    }
                    Button("Cancel") { vm.cancelDownload(for: item) }
                        .adaptiveSecondaryButtonStyle()
                        .controlSize(.small)
                }
            }
            .inspectorCard(padding: 10)

        case .paused:
            HStack(spacing: 8) {
                Button {
                    vm.resumeDownload(for: item)
                } label: {
                    Label("Resume", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .adaptiveProminentButtonStyle()
                .tint(.orange)

                Button {
                    vm.refreshLink(for: item)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .adaptiveSecondaryButtonStyle()
                .help("Refresh expired session link before resuming")

                Button("Cancel") {
                    vm.cancelDownload(for: item)
                }
                .adaptiveSecondaryButtonStyle()
            }

        case .completed(let localPath):
            HStack(spacing: 8) {
                Button {
                    vm.revealInFinder(for: item)
                } label: {
                    Label("Show in Finder", systemImage: "folder.fill")
                        .frame(maxWidth: .infinity)
                }
                .adaptiveSecondaryButtonStyle()

                if FileManager.default.fileExists(atPath: localPath) {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: localPath))
                    } label: {
                        Image(systemName: "arrow.up.forward.square")
                    }
                    .adaptiveSecondaryButtonStyle()
                    .help("Open file")
                }
            }
        }
    }

    @ViewBuilder
    private func mirrorsCard(item: ResolvedFileItem, mirrors: [ResolvedFileItem]) -> some View {
        let pooledCount = Aria2DownloadManager.poolableURIs(primary: item, mirrors: mirrors).count
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionHeader("Mirrors (\(mirrors.count))")
                Spacer()
                if pooledCount > 1 {
                    Text("Pooled")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.green.opacity(0.12), in: Capsule())
                        .help("aria2c will pool \(pooledCount) compatible mirrors concurrently")
                }
            }

            VStack(spacing: 4) {
                ForEach(mirrors) { m in
                    let isActive = m.id == item.id
                    Button {
                        if m.status.isResolved {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                vm.selectMirror(m, replacing: item)
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 12.5))
                                .foregroundStyle(isActive ? Color.accentColor : Color.secondary.opacity(0.45))

                            Image(systemName: m.host.symbolName)
                                .font(.system(size: 11.5))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(m.host.accentColor)
                                .frame(width: 15)

                            Text(m.host.rawValue)
                                .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                                .foregroundStyle(isActive ? .primary : .secondary)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            if m.status.isResolved {
                                CapabilityTag(capability: m.resumability, compact: true)
                            } else if m.status.isFailed {
                                Text("Failed")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.red)
                            } else {
                                ProgressView().controlSize(.mini)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isActive ? Color.accentColor.opacity(0.11) : Color.primary.opacity(0.025))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!m.status.isResolved)
                }
            }
        }
        .inspectorCard()
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
    }

    private func copyableURLRow(label: String, value: String, copyLabel: String, openURL: URL? = nil) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)

            Text(value)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.88))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let openURL {
                Button {
                    NSWorkspace.shared.open(openURL)
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.borderless)
                .help("Open source URL in browser")
            }

            copyIconButton(value, label: copyLabel, help: "Copy \(label.lowercased()) URL")
        }
    }

    private func copyIconButton(_ value: String, label: String, help: String) -> some View {
        Button {
            vm.copyToClipboard(value, label: label)
        } label: {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    private func commandButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11.5, weight: .medium))
                .frame(maxWidth: .infinity)
        }
        .adaptiveSecondaryButtonStyle()
        .controlSize(.small)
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
                .frame(width: 64, alignment: .trailing)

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
