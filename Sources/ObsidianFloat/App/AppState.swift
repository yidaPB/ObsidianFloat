import Foundation
import Combine
import AppKit
import ObsidianFloatCore

@MainActor
public final class AppState: ObservableObject {
    public let settings: AppSettings
    public let vaultService = VaultService()

    @Published public var discoveredVaults: [VaultInfo] = []
    @Published public var indexedNotes: [NoteItem] = []
    @Published public var indexedTags: [String] = []
    @Published public var isIndexing: Bool = false

    @Published public var quickCaptureText: String = "" {
        didSet {
            UserDefaults.standard.set(quickCaptureText, forKey: "quickCaptureDraft")
        }
    }

    @Published public var activeLiveNote: NoteItem?
    @Published public var liveNoteContent: String = ""
    @Published public var liveNoteDirty: Bool = false
    @Published public var liveNoteConflictMessage: String?
    @Published public var lastSavedAt: Date?

    @Published public var isCollapsed: Bool = false
    @Published public var isZoomed: Bool = false
    @Published public var showQuickSwitcher: Bool = false
    @Published public var toastMessage: String?
    @Published public var toastIsError: Bool = false
    @Published public var hotkeyStatusError: String?
    @Published public var collapseHotkeyStatusError: String?

    private var activeLiveNoteModifiedAt: Date?
    private var activeLiveNoteBaseContent: String = ""
    private var pendingConflictKeepBothContent: String?
    private var liveNoteSaveTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    public var onWindowSettingsChanged: (() -> Void)?
    public var onHotkeyChanged: (() -> Void)?
    public var onCollapseHotkeyChanged: (() -> Void)?
    public var onToggleWindowRequested: (() -> Void)?
    public var onToggleCollapseRequested: (() -> Void)?
    public var onToggleZoomRequested: (() -> Void)?
    public var onHideWindowRequested: (() -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?

    public init(settings: AppSettings = AppSettings()) {
        self.settings = settings
        self.quickCaptureText = UserDefaults.standard.string(forKey: "quickCaptureDraft") ?? ""

        settings.onWindowSettingsDidChange = { [weak self] in
            self?.onWindowSettingsChanged?()
        }
        settings.onHotkeyDidChange = { [weak self] in
            self?.onHotkeyChanged?()
        }
        settings.onCollapseHotkeyDidChange = { [weak self] in
            self?.onCollapseHotkeyChanged?()
        }

        refreshVaultsAndIndex()
    }

    // MARK: - Current Vault

    public var currentVaultURL: URL? {
        let path = settings.selectedVaultPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    public var currentVaultName: String {
        if let match = discoveredVaults.first(where: { $0.path == settings.selectedVaultPath }) {
            return match.name
        }
        return currentVaultURL?.lastPathComponent ?? "未选择 Vault"
    }

    public var currentEditorTextBindingKey: String {
        switch settings.editorMode {
        case .quickCapture:
            return "quick-capture"
        case .liveNote:
            return "live-\(activeLiveNote?.relativePath ?? "none")"
        }
    }

    // MARK: - Vault Discovery & Indexing

    public func refreshVaultsAndIndex() {
        discoveredVaults = vaultService.discoverVaults()
        if currentVaultURL == nil, let first = discoveredVaults.first {
            settings.selectedVaultPath = first.path
        }
        reindexVault()
        restoreLastLiveNoteIfNeeded()
    }

    public func selectVault(path: String) {
        flushLiveNoteSync()
        settings.selectedVaultPath = path
        activeLiveNote = nil
        liveNoteContent = ""
        liveNoteDirty = false
        liveNoteConflictMessage = nil
        reindexVault()
        if settings.editorMode == .liveNote {
            openDailyNoteInLiveMode()
        }
    }

    public func reindexVault() {
        guard let vaultURL = currentVaultURL else {
            indexedNotes = []
            indexedTags = []
            return
        }
        isIndexing = true
        Task {
            let result = await vaultService.indexVault(vaultURL: vaultURL)
            self.indexedNotes = result.notes
            self.indexedTags = result.tags
            self.isIndexing = false
            if self.activeLiveNote == nil && !self.settings.lastLiveNotePath.isEmpty {
                self.restoreLastLiveNoteIfNeeded()
            }
        }
    }

    private func restoreLastLiveNoteIfNeeded() {
        guard activeLiveNote == nil, let vaultURL = currentVaultURL else { return }
        let lastRel = settings.lastLiveNotePath
        if !lastRel.isEmpty {
            let candidate = vaultURL.appendingPathComponent(lastRel)
            if FileManager.default.fileExists(atPath: candidate.path) {
                let item = NoteItem(relativePath: lastRel, url: candidate, modifiedAt: Date())
                openLiveNote(item)
                return
            }
        }
        if settings.editorMode == .liveNote {
            openDailyNoteInLiveMode()
        }
    }

    // MARK: - Mode Switching

    public func switchMode(to mode: EditorMode) {
        guard settings.editorMode != mode else { return }
        if settings.editorMode == .liveNote {
            flushLiveNoteSync()
        }
        settings.editorMode = mode
        if mode == .liveNote && activeLiveNote == nil {
            restoreLastLiveNoteIfNeeded()
            if activeLiveNote == nil {
                openDailyNoteInLiveMode()
            }
        } else if mode == .liveNote {
            reloadActiveLiveNoteIfModifiedExternally()
        }
    }

    // MARK: - Quick Capture

    public func submitQuickCapture() {
        guard let vaultURL = currentVaultURL else {
            showToast("请先在设置中选择 Obsidian Vault", isError: true)
            return
        }
        do {
            let result = try vaultService.appendCapture(
                vaultURL: vaultURL,
                target: settings.captureTarget,
                inboxRelativePath: settings.inboxRelativePath,
                heading: settings.dailyNoteHeading,
                prependTimestamp: settings.prependTimestampOnCapture,
                timestampFormat: settings.timestampFormat,
                rawText: quickCaptureText
            )
            quickCaptureText = ""
            let filename = (result.relativePath as NSString).lastPathComponent
            showToast("已写入 \(filename)", isError: false)
            reindexVault()
            // If the same file happens to be open in Live Mode, refresh it cleanly
            if activeLiveNote?.relativePath == result.relativePath {
                if let loaded = try? vaultService.readNote(at: result.fileURL) {
                    liveNoteContent = loaded.content
                    activeLiveNoteBaseContent = loaded.content
                    activeLiveNoteModifiedAt = loaded.modifiedAt
                    pendingConflictKeepBothContent = nil
                    liveNoteDirty = false
                }
            }
        } catch VaultError.emptyContent {
            showToast("先输入一些内容再写入", isError: true)
        } catch {
            showToast("写入失败: \(error.localizedDescription)", isError: true)
        }
    }

    public func dailyNotePreviewName() -> String {
        guard let vaultURL = currentVaultURL else { return "今日日记" }
        let rel = vaultService.dailyNoteRelativePath(vaultURL: vaultURL)
        return ((rel as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    // MARK: - Live Note Editing

    public func openDailyNoteInLiveMode() {
        guard let vaultURL = currentVaultURL else { return }
        let rel = vaultService.dailyNoteRelativePath(vaultURL: vaultURL)
        do {
            let url = try vaultService.ensureNoteExists(vaultURL: vaultURL, relativePath: rel, isDailyNote: true)
            let item = NoteItem(relativePath: rel, url: url, modifiedAt: Date())
            openLiveNote(item)
            settings.editorMode = .liveNote
            reindexVault()
        } catch {
            showToast("无法打开今日日记: \(error.localizedDescription)", isError: true)
        }
    }

    public func openInboxInLiveMode() {
        guard let vaultURL = currentVaultURL else { return }
        let clean = settings.inboxRelativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = clean.isEmpty ? "Inbox.md" : clean
        let rel = base.hasSuffix(".md") ? base : "\(base).md"
        do {
            let url = try vaultService.ensureNoteExists(vaultURL: vaultURL, relativePath: rel, isDailyNote: false)
            let item = NoteItem(relativePath: rel, url: url, modifiedAt: Date())
            openLiveNote(item)
            settings.editorMode = .liveNote
            reindexVault()
        } catch {
            showToast("无法打开收集箱: \(error.localizedDescription)", isError: true)
        }
    }

    public func openLiveNote(_ note: NoteItem) {
        if activeLiveNote?.relativePath != note.relativePath {
            flushLiveNoteSync()
        }
        do {
            let loaded = try vaultService.readNote(at: note.url)
            activeLiveNote = note
            liveNoteContent = loaded.content
            activeLiveNoteBaseContent = loaded.content
            activeLiveNoteModifiedAt = loaded.modifiedAt
            liveNoteDirty = false
            liveNoteConflictMessage = nil
            pendingConflictKeepBothContent = nil
            settings.lastLiveNotePath = note.relativePath
            settings.editorMode = .liveNote
            showQuickSwitcher = false
        } catch {
            showToast("读取笔记失败: \(error.localizedDescription)", isError: true)
        }
    }

    public func openLiveNote(relativePath: String) {
        guard let vaultURL = currentVaultURL else { return }
        let clean = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !clean.isEmpty else { return }
        let withExt = clean.hasSuffix(".md") ? clean : "\(clean).md"
        let fileURL = vaultURL.appendingPathComponent(withExt)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            showToast("未找到笔记: \(withExt)", isError: true)
            return
        }
        let item = NoteItem(relativePath: withExt, url: fileURL, modifiedAt: Date())
        openLiveNote(item)
    }

    public func applySyncedConfig(
        vaultPath: String?,
        inboxPath: String?,
        heading: String?,
        attachmentFolder: String?,
        prependTimestamp: Bool?,
        timestampFormat: String?
    ) {
        if let vp = vaultPath?.trimmingCharacters(in: .whitespacesAndNewlines), !vp.isEmpty {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: vp, isDirectory: &isDir), isDir.boolValue {
                selectVault(path: vp)
            }
        }
        if let inboxPath {
            settings.inboxRelativePath = inboxPath
        }
        if let heading {
            settings.dailyNoteHeading = heading
        }
        if let attachmentFolder {
            settings.attachmentFolderOverride = attachmentFolder
        }
        if let prependTimestamp {
            settings.prependTimestampOnCapture = prependTimestamp
        }
        if let timestampFormat, !timestampFormat.isEmpty {
            settings.timestampFormat = timestampFormat
        }
        reindexVault()
        showToast("已从 Obsidian 导入配置", isError: false)
    }

    public func createAndOpenNote(title: String) {
        guard let vaultURL = currentVaultURL else {
            showToast("请先选择 Vault", isError: true)
            return
        }
        do {
            let note = try vaultService.createNote(vaultURL: vaultURL, title: title)
            openLiveNote(note)
            reindexVault()
            showToast("已创建 \(note.title)", isError: false)
        } catch {
            showToast("创建笔记失败: \(error.localizedDescription)", isError: true)
        }
    }

    public func updateLiveNoteContent(_ newValue: String) {
        guard newValue != liveNoteContent else { return }
        liveNoteContent = newValue
        liveNoteDirty = true
        scheduleLiveNoteSave()
    }

    private func scheduleLiveNoteSave() {
        liveNoteSaveTask?.cancel()
        liveNoteSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.flushLiveNoteSync()
        }
    }

    public func flushLiveNoteSync(force: Bool = false) {
        liveNoteSaveTask?.cancel()
        liveNoteSaveTask = nil
        guard liveNoteDirty, let note = activeLiveNote else { return }
        do {
            let result = try vaultService.saveLiveNoteWithMerge(
                localContent: liveNoteContent,
                baseContent: activeLiveNoteBaseContent,
                to: note.url,
                expectedModifiedAt: activeLiveNoteModifiedAt,
                force: force
            )
            activeLiveNoteModifiedAt = result.modifiedAt
            activeLiveNoteBaseContent = result.content
            if result.mergedExternalChanges {
                liveNoteContent = result.content
                showToast("已自动合并外部更新", isError: false)
            }
            liveNoteDirty = false
            liveNoteConflictMessage = nil
            pendingConflictKeepBothContent = nil
            lastSavedAt = Date()
        } catch VaultError.mergeConflict(_, let keepBothContent) {
            pendingConflictKeepBothContent = keepBothContent
            liveNoteConflictMessage = "同一段落与外部修改冲突"
        } catch VaultError.externalConflict {
            liveNoteConflictMessage = "文件刚被 Obsidian 或外部修改"
        } catch {
            showToast("保存失败: \(error.localizedDescription)", isError: true)
        }
    }

    public func resolveConflictKeepingBoth() {
        guard let keepBoth = pendingConflictKeepBothContent else {
            flushLiveNoteSync(force: true)
            return
        }
        liveNoteContent = keepBoth
        liveNoteDirty = true
        flushLiveNoteSync(force: true)
        showToast("已合并保留双方修改", isError: false)
    }

    public func reloadActiveLiveNoteFromDisk() {
        guard let note = activeLiveNote else { return }
        liveNoteDirty = false
        openLiveNote(note)
        showToast("已重新加载磁盘版本", isError: false)
    }

    public func reloadActiveLiveNoteIfModifiedExternally() {
        guard let note = activeLiveNote, !liveNoteDirty else { return }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: note.url.path),
              let diskMtime = attrs[.modificationDate] as? Date,
              let knownMtime = activeLiveNoteModifiedAt,
              diskMtime.timeIntervalSince(knownMtime) > 1.0 else {
            return
        }
        if let loaded = try? vaultService.readNote(at: note.url) {
            liveNoteContent = loaded.content
            activeLiveNoteBaseContent = loaded.content
            activeLiveNoteModifiedAt = loaded.modifiedAt
            liveNoteConflictMessage = nil
            pendingConflictKeepBothContent = nil
        }
    }

    // MARK: - Attachments / Images

    public func saveImageToVault(_ data: Data, fileExtension: String = "png") -> String? {
        saveAttachmentToVault(data, originalFilename: nil, fileExtension: fileExtension)
    }

    public func saveAttachmentToVault(_ data: Data, originalFilename: String?, fileExtension: String = "png") -> String? {
        guard let vaultURL = currentVaultURL else {
            showToast("请先选择 Vault 以保存附件", isError: true)
            return nil
        }
        let currentURL: URL? = settings.editorMode == .liveNote ? activeLiveNote?.url : nil
        do {
            let filename = try vaultService.saveAttachmentData(
                data,
                originalFilename: originalFilename,
                fileExtension: fileExtension,
                vaultURL: vaultURL,
                currentNoteURL: currentURL,
                overrideFolder: settings.attachmentFolderOverride
            )
            showToast("已保存附件 \(filename)", isError: false)
            return filename
        } catch {
            showToast("附件保存失败: \(error.localizedDescription)", isError: true)
            return nil
        }
    }



    // MARK: - Open in Obsidian

    public func openCurrentInObsidian() {
        guard let vaultURL = currentVaultURL else { return }
        let relPath: String
        switch settings.editorMode {
        case .liveNote:
            if let note = activeLiveNote {
                flushLiveNoteSync()
                relPath = note.relativePath
            } else {
                relPath = vaultService.dailyNoteRelativePath(vaultURL: vaultURL)
            }
        case .quickCapture:
            switch settings.captureTarget {
            case .dailyNote:
                relPath = vaultService.dailyNoteRelativePath(vaultURL: vaultURL)
            case .inbox:
                relPath = settings.inboxRelativePath
            }
        }
        if let url = vaultService.obsidianOpenURL(vaultName: currentVaultName, relativePath: relPath) {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Timestamp & Autocomplete

    public func formattedTimestampNow() -> String {
        MomentDateFormatter.string(from: Date(), momentFormat: settings.timestampFormat)
    }

    public func searchNotes(query: String, limit: Int = 30) -> [NoteItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            return Array(indexedNotes.prefix(limit))
        }
        let scored: [(NoteItem, Int)] = indexedNotes.compactMap { note in
            let titleLower = note.title.lowercased()
            let relLower = note.relativePath.lowercased()
            if titleLower == q { return (note, 1000) }
            if titleLower.hasPrefix(q) { return (note, 800) }
            if titleLower.contains(q) { return (note, 500) }
            if relLower.contains(q) { return (note, 300) }
            if fuzzyMatch(query: q, target: titleLower) { return (note, 150) }
            return nil
        }
        return scored
            .sorted {
                if $0.1 != $1.1 { return $0.1 > $1.1 }
                return $0.0.modifiedAt > $1.0.modifiedAt
            }
            .prefix(limit)
            .map(\.0)
    }

    public func searchTags(query: String, limit: Int = 20) -> [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            return Array(indexedTags.prefix(limit))
        }
        let prefixMatches = indexedTags.filter { $0.lowercased().hasPrefix(q) }
        let containsMatches = indexedTags.filter { !$0.lowercased().hasPrefix(q) && $0.lowercased().contains(q) }
        return Array((prefixMatches + containsMatches).prefix(limit))
    }

    private func fuzzyMatch(query: String, target: String) -> Bool {
        var idx = target.startIndex
        for ch in query {
            guard let found = target[idx...].firstIndex(of: ch) else { return false }
            idx = target.index(after: found)
        }
        return true
    }

    // MARK: - Toast

    public func showToast(_ message: String, isError: Bool) {
        toastTask?.cancel()
        toastMessage = message
        toastIsError = isError
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }
}
