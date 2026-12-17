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
    @Published public var indexErrorMessage: String?

    @Published public var quickCaptureText: String = "" {
        didSet {
            scheduleQuickCaptureDraftSave()
        }
    }

    @Published public var activeLiveNote: NoteItem?
    @Published public var liveNoteContent: String = ""
    @Published public var liveNoteDirty: Bool = false
    @Published public var liveNoteConflictMessage: String?
    @Published public var lastSavedAt: Date?

    @Published public var isCollapsed: Bool = false
    @Published public var showQuickSwitcher: Bool = false
    @Published public var showVaultOnboarding: Bool = false
    @Published public var toastMessage: String?
    @Published public var toastIsError: Bool = false
    @Published public var hotkeyStatusError: String?
    @Published public var collapseHotkeyStatusError: String?

    private var activeLiveNoteModifiedAt: Date?
    private var activeLiveNoteBaseContent: String = ""
    private var pendingConflictKeepBothContent: String?
    private var liveNoteSaveTask: Task<Void, Never>?
    private var toastDismissWorkItem: DispatchWorkItem?
    private var quickCaptureDraftSaveWorkItem: DispatchWorkItem?
    private var indexNotesTask: Task<Void, Never>?
    private var indexTagsTask: Task<Void, Never>?
    private var noteSearchIndex: [(note: NoteItem, titleLower: String, relLower: String)] = []
    private var cachedDailyNotePreview: (vaultPath: String, dayKey: String, name: String)?

    public var onWindowSettingsChanged: (() -> Void)?
    public var onHotkeyChanged: (() -> Void)?
    public var onCollapseHotkeyChanged: (() -> Void)?
    public var onToggleWindowRequested: (() -> Void)?
    public var onToggleCollapseRequested: (() -> Void)?
    public var onHideWindowRequested: (() -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?
    public var onMakePanelKeyRequested: (() -> Void)?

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
        if !settings.hasConfirmedVault || currentVaultURL == nil {
            showVaultOnboarding = true
        }
        reindexVault()
        if settings.hasConfirmedVault {
            restoreLastLiveNoteIfNeeded()
        }
    }

    public func selectVault(path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == settings.selectedVaultPath && settings.hasConfirmedVault && currentVaultURL != nil {
            return
        }
        flushLiveNoteSync()
        settings.selectedVaultPath = trimmed
        if currentVaultURL != nil {
            settings.hasConfirmedVault = true
            showVaultOnboarding = false
        }
        activeLiveNote = nil
        liveNoteContent = ""
        liveNoteDirty = false
        liveNoteConflictMessage = nil
        cachedDailyNotePreview = nil
        if settings.editorMode == .liveNote {
            openDailyNoteInLiveMode(triggerReindex: false)
        }
        reindexVault()
    }

    public func previewVaultForOnboarding(path: String) {
        settings.selectedVaultPath = path
        cachedDailyNotePreview = nil
        reindexVault()
    }

    public func confirmVaultSelection(path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showToast("请先选择一个有效的 Vault 目录", isError: true)
            return
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: trimmed, isDirectory: &isDir), isDir.boolValue else {
            showToast("该路径不存在或不是文件夹", isError: true)
            return
        }
        flushLiveNoteSync()
        settings.selectedVaultPath = trimmed
        settings.hasConfirmedVault = true
        showVaultOnboarding = false
        activeLiveNote = nil
        liveNoteContent = ""
        liveNoteDirty = false
        liveNoteConflictMessage = nil
        cachedDailyNotePreview = nil
        if settings.editorMode == .liveNote {
            openDailyNoteInLiveMode(triggerReindex: false)
        }
        reindexVault(showCompletionToast: true)
    }

    public func reindexVault(showCompletionToast: Bool = false, includeTags: Bool = true) {
        indexNotesTask?.cancel()
        if includeTags {
            indexTagsTask?.cancel()
        }
        guard let vaultURL = currentVaultURL else {
            indexedNotes = []
            noteSearchIndex = []
            indexedTags = []
            indexErrorMessage = nil
            isIndexing = false
            return
        }
        isIndexing = true
        indexErrorMessage = nil
        indexNotesTask = Task { [weak self] in
            guard let self else { return }
            let scan = await self.vaultService.scanNotes(vaultURL: vaultURL)
            guard !Task.isCancelled else { return }
            self.indexedNotes = scan.notes
            self.noteSearchIndex = scan.notes.map { ($0, $0.title.lowercased(), $0.relativePath.lowercased()) }
            self.indexErrorMessage = scan.errorMessage
            self.isIndexing = false

            if let err = scan.errorMessage {
                if showCompletionToast {
                    self.showToast(err, isError: true)
                }
                return
            }
            if showCompletionToast {
                self.showToast("已确认 Vault（识别到 \(scan.notes.count) 篇笔记）", isError: false)
            }
            if self.settings.hasConfirmedVault && self.activeLiveNote == nil && !self.settings.lastLiveNotePath.isEmpty {
                self.restoreLastLiveNoteIfNeeded()
            }

            if includeTags {
                let notesSnapshot = scan.notes
                self.indexTagsTask = Task { [weak self] in
                    guard let self else { return }
                    let tags = await self.vaultService.extractTags(from: notesSnapshot)
                    guard !Task.isCancelled else { return }
                    self.indexedTags = tags
                }
            }
        }
    }

    private func restoreLastLiveNoteIfNeeded() {
        guard activeLiveNote == nil, let vaultURL = currentVaultURL else { return }
        let savedMode = settings.editorMode
        let lastRel = settings.lastLiveNotePath
        if !lastRel.isEmpty {
            let candidate = vaultURL.appendingPathComponent(lastRel)
            if FileManager.default.fileExists(atPath: candidate.path) {
                let item = NoteItem(relativePath: lastRel, url: candidate, modifiedAt: Date())
                openLiveNote(item)
                settings.editorMode = savedMode
                return
            }
        }
        if savedMode == .liveNote {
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
        let dayKey = MomentDateFormatter.string(from: Date(), momentFormat: "YYYY-MM-DD")
        if let cached = cachedDailyNotePreview,
           cached.vaultPath == vaultURL.path,
           cached.dayKey == dayKey {
            return cached.name
        }
        let rel = vaultService.dailyNoteRelativePath(vaultURL: vaultURL)
        let name = ((rel as NSString).lastPathComponent as NSString).deletingPathExtension
        cachedDailyNotePreview = (vaultURL.path, dayKey, name)
        return name
    }

    private func scheduleQuickCaptureDraftSave() {
        quickCaptureDraftSaveWorkItem?.cancel()
        let snapshot = quickCaptureText
        let item = DispatchWorkItem {
            UserDefaults.standard.set(snapshot, forKey: "quickCaptureDraft")
        }
        quickCaptureDraftSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    // MARK: - Live Note Editing

    public func openDailyNoteInLiveMode(triggerReindex: Bool = true) {
        guard let vaultURL = currentVaultURL else { return }
        let rel = vaultService.dailyNoteRelativePath(vaultURL: vaultURL)
        do {
            let url = try vaultService.ensureNoteExists(vaultURL: vaultURL, relativePath: rel, isDailyNote: true)
            let item = NoteItem(relativePath: rel, url: url, modifiedAt: Date())
            openLiveNote(item)
            settings.editorMode = .liveNote
            if triggerReindex {
                reindexVault()
            }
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
        let scored: [(NoteItem, Int)] = noteSearchIndex.compactMap { entry in
            if entry.titleLower == q { return (entry.note, 1000) }
            if entry.titleLower.hasPrefix(q) { return (entry.note, 800) }
            if entry.titleLower.contains(q) { return (entry.note, 500) }
            if entry.relLower.contains(q) { return (entry.note, 300) }
            if fuzzyMatch(query: q, target: entry.titleLower) { return (entry.note, 150) }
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
        toastDismissWorkItem?.cancel()
        toastMessage = message
        toastIsError = isError
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.toastMessage = nil
            self.toastDismissWorkItem = nil
        }
        toastDismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: workItem)
    }

    public func dismissToast() {
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        toastMessage = nil
    }
}
