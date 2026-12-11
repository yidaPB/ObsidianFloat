import Foundation
import AppKit

public struct VaultIndexResult: Sendable {
    public let notes: [NoteItem]
    public let tags: [String]
    public let errorMessage: String?

    public init(notes: [NoteItem], tags: [String], errorMessage: String? = nil) {
        self.notes = notes
        self.tags = tags
        self.errorMessage = errorMessage
    }
}

public struct ObsidianAppConfig: Sendable {
    public var attachmentFolderPath: String = ""
    public var newFileFolderPath: String = ""
}

public enum NoteMergeResult: Equatable, Sendable {
    case merged(String, hadExternalChanges: Bool)
    case conflict(keepBothPreview: String)
}

public struct LiveNoteSaveResult: Equatable, Sendable {
    public let content: String
    public let modifiedAt: Date
    public let mergedExternalChanges: Bool
}

public enum VaultError: LocalizedError, Sendable {
    case noVaultSelected
    case invalidPath
    case emptyContent
    case externalConflict(Date)
    case mergeConflict(diskModifiedAt: Date, keepBothContent: String)

    public var errorDescription: String? {
        switch self {
        case .noVaultSelected: return "未选择 Obsidian Vault 目录"
        case .invalidPath: return "无效的笔记路径"
        case .emptyContent: return "内容为空，未写入"
        case .externalConflict, .mergeConflict: return "文件已被外部（如 Obsidian）修改"
        }
    }
}

public final class VaultService: Sendable {
    public init() {}

    // MARK: - Vault Discovery

    public func discoverVaults() -> [VaultInfo] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let configURL = home.appendingPathComponent("Library/Application Support/obsidian/obsidian.json")

        struct RankedVault {
            let info: VaultInfo
            let isOpen: Bool
            let timestamp: Double
        }

        var seenPaths = Set<String>()
        var ranked: [RankedVault] = []

        if let data = try? Data(contentsOf: configURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let vaultsDict = json["vaults"] as? [String: [String: Any]] {
            for (id, info) in vaultsDict {
                guard let rawPath = info["path"] as? String else { continue }
                let path = URL(fileURLWithPath: rawPath).standardizedFileURL.path
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue, !seenPaths.contains(path) {
                    seenPaths.insert(path)
                    let name = URL(fileURLWithPath: path).lastPathComponent
                    let isOpen = (info["open"] as? Bool) ?? false
                    let ts = (info["ts"] as? Double) ?? Double(info["ts"] as? Int ?? 0)
                    ranked.append(RankedVault(info: VaultInfo(id: id, name: name, path: path), isOpen: isOpen, timestamp: ts))
                }
            }
        }

        // Also scan iCloud Obsidian folder in case vaults aren't listed in obsidian.json
        let iCloudObsidian = home.appendingPathComponent("Library/Mobile Documents/iCloud~md~obsidian/Documents")
        if let children = try? fm.contentsOfDirectory(at: iCloudObsidian, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for child in children {
                let path = child.standardizedFileURL.path
                guard !seenPaths.contains(path) else { continue }
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue,
                   fm.fileExists(atPath: child.appendingPathComponent(".obsidian").path) {
                    seenPaths.insert(path)
                    ranked.append(RankedVault(
                        info: VaultInfo(id: "icloud-\(child.lastPathComponent)", name: child.lastPathComponent, path: path),
                        isOpen: false,
                        timestamp: 0
                    ))
                }
            }
        }

        return ranked.sorted { lhs, rhs in
            if lhs.isOpen != rhs.isOpen { return lhs.isOpen && !rhs.isOpen }
            if lhs.timestamp != rhs.timestamp { return lhs.timestamp > rhs.timestamp }
            return lhs.info.name.localizedCaseInsensitiveCompare(rhs.info.name) == .orderedAscending
        }.map(\.info)
    }

    // MARK: - Obsidian Config Parsing

    public func loadDailyNoteConfig(vaultURL: URL) -> DailyNoteConfig {
        let url = vaultURL.appendingPathComponent(".obsidian/daily-notes.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .default
        }
        let folder = (json["folder"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let format = (json["format"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "YYYY-MM-DD"
        let template = (json["template"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return DailyNoteConfig(folder: folder, format: format, templatePath: template)
    }

    public func loadObsidianAppConfig(vaultURL: URL) -> ObsidianAppConfig {
        let url = vaultURL.appendingPathComponent(".obsidian/app.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ObsidianAppConfig()
        }
        var cfg = ObsidianAppConfig()
        cfg.attachmentFolderPath = json["attachmentFolderPath"] as? String ?? ""
        cfg.newFileFolderPath = json["newFileFolderPath"] as? String ?? ""
        return cfg
    }

    // MARK: - Indexing Notes & Tags

    /// Fast Phase-1 scan: enumerates Markdown filenames & modification dates only (zero file content reads).
    public func scanNotes(vaultURL: URL) async -> (notes: [NoteItem], errorMessage: String?) {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let resolvedVaultURL = vaultURL.resolvingSymlinksInPath().standardizedFileURL

            do {
                _ = try fm.contentsOfDirectory(atPath: resolvedVaultURL.path)
            } catch {
                return (
                    notes: [],
                    errorMessage: "无法读取目录（请重新选择该 Vault 以授予访问权限）：\(error.localizedDescription)"
                )
            }

            let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey]
            guard let enumerator = fm.enumerator(
                at: resolvedVaultURL,
                includingPropertiesForKeys: keys,
                options: [.skipsPackageDescendants]
            ) else {
                return (notes: [], errorMessage: "无法遍历 Vault 目录")
            }

            let basePath = resolvedVaultURL.path
            let basePrefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
            let rawBasePath = vaultURL.standardizedFileURL.path
            let rawBasePrefix = rawBasePath.hasSuffix("/") ? rawBasePath : rawBasePath + "/"
            var notes: [NoteItem] = []

            while let next = enumerator.nextObject() as? URL {
                if Task.isCancelled { return (notes: [], errorMessage: nil) }
                let name = next.lastPathComponent
                if name.hasPrefix(".") || name == "node_modules" {
                    if (try? next.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                        enumerator.skipDescendants()
                    }
                    continue
                }

                let ext = next.pathExtension.lowercased()
                guard ext == "md" || ext == "markdown" else { continue }

                guard let vals = try? next.resourceValues(forKeys: Set(keys)),
                      vals.isRegularFile == true else {
                    continue
                }

                let fullPath = next.standardizedFileURL.path
                let relPath: String
                if fullPath.hasPrefix(basePrefix) {
                    relPath = String(fullPath.dropFirst(basePrefix.count))
                } else if fullPath.hasPrefix(rawBasePrefix) {
                    relPath = String(fullPath.dropFirst(rawBasePrefix.count))
                } else {
                    relPath = next.lastPathComponent
                }

                let mtime = vals.contentModificationDate ?? Date.distantPast
                notes.append(NoteItem(relativePath: relPath, url: next, modifiedAt: mtime))
            }

            notes.sort { $0.modifiedAt > $1.modifiedAt }
            return (notes: notes, errorMessage: nil)
        }.value
    }

    /// Background Phase-2 scan: extracts #tags by reading only the first 8KB of each note via FileHandle.
    public func extractTags(from notes: [NoteItem]) async -> [String] {
        await Task.detached(priority: .utility) {
            guard let tagRegex = try? NSRegularExpression(
                pattern: #"(?:^|\s)#([A-Za-z0-9_\-\u4e00-\u9fff/]+)"#,
                options: [.anchorsMatchLines]
            ) else {
                return []
            }

            var tagCounts: [String: Int] = [:]
            for note in notes {
                if Task.isCancelled { return [] }
                guard let handle = try? FileHandle(forReadingFrom: note.url) else { continue }
                defer { try? handle.close() }
                guard let data = try? handle.read(upToCount: 8_192),
                      !data.isEmpty,
                      let content = String(data: data, encoding: .utf8) else {
                    continue
                }
                let ns = content as NSString
                let matches = tagRegex.matches(in: content, range: NSRange(location: 0, length: ns.length))
                for m in matches where m.numberOfRanges > 1 {
                    let tag = ns.substring(with: m.range(at: 1))
                    if tag.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) != nil {
                        tagCounts[tag, default: 0] += 1
                    }
                }
            }

            return tagCounts.sorted {
                if $0.value != $1.value { return $0.value > $1.value }
                return $0.key < $1.key
            }.map(\.key)
        }.value
    }

    public func indexVault(vaultURL: URL) async -> VaultIndexResult {
        let scan = await scanNotes(vaultURL: vaultURL)
        if let err = scan.errorMessage {
            return VaultIndexResult(notes: [], tags: [], errorMessage: err)
        }
        let tags = await extractTags(from: scan.notes)
        return VaultIndexResult(notes: scan.notes, tags: tags, errorMessage: nil)
    }

    // MARK: - Daily Note & Inbox

    public func dailyNoteRelativePath(vaultURL: URL, date: Date = Date()) -> String {
        let config = loadDailyNoteConfig(vaultURL: vaultURL)
        let filename = MomentDateFormatter.string(from: date, momentFormat: config.format) + ".md"
        if config.folder.isEmpty {
            return filename
        }
        return "\(config.folder)/\(filename)"
    }

    public func ensureNoteExists(vaultURL: URL, relativePath: String, isDailyNote: Bool, date: Date = Date()) throws -> URL {
        let cleanRel = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanRel.isEmpty else { throw VaultError.invalidPath }
        let fileURL = vaultURL.appendingPathComponent(cleanRel)
        let fm = FileManager.default

        if !fm.fileExists(atPath: fileURL.path) {
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            var initialContent = ""
            if isDailyNote {
                let config = loadDailyNoteConfig(vaultURL: vaultURL)
                if let templateRel = config.templatePath {
                    let candidatePaths = [
                        templateRel.hasSuffix(".md") ? templateRel : "\(templateRel).md",
                        templateRel
                    ]
                    for cand in candidatePaths {
                        let templateURL = vaultURL.appendingPathComponent(cand)
                        if let raw = try? String(contentsOf: templateURL, encoding: .utf8) {
                            let title = fileURL.deletingPathExtension().lastPathComponent
                            initialContent = renderTemplate(raw, title: title, date: date)
                            break
                        }
                    }
                }
            }
            try initialContent.write(to: fileURL, atomically: true, encoding: .utf8)
        }
        return fileURL
    }

    public func renderTemplate(_ template: String, title: String, date: Date = Date()) -> String {
        var result = template
            .replacingOccurrences(of: "{{title}}", with: title)
            .replacingOccurrences(of: "{{date}}", with: MomentDateFormatter.string(from: date, momentFormat: "YYYY-MM-DD"))
            .replacingOccurrences(of: "{{time}}", with: MomentDateFormatter.string(from: date, momentFormat: "HH:mm"))

        // Support {{date:FORMAT}} and {{time:FORMAT}}
        if let regex = try? NSRegularExpression(pattern: #"\{\{(?:date|time):([^}]+)\}\}"#) {
            let ns = result as NSString
            let matches = regex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() where m.numberOfRanges > 1 {
                let fmt = ns.substring(with: m.range(at: 1))
                let formatted = MomentDateFormatter.string(from: date, momentFormat: fmt)
                result = (result as NSString).replacingCharacters(in: m.range, with: formatted)
            }
        }
        return result
    }

    // MARK: - Quick Capture Append

    public func appendCapture(
        vaultURL: URL,
        target: CaptureTarget,
        inboxRelativePath: String,
        heading: String,
        prependTimestamp: Bool,
        timestampFormat: String,
        rawText: String,
        date: Date = Date()
    ) throws -> (fileURL: URL, relativePath: String, appendedText: String) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VaultError.emptyContent }

        let relPath: String
        let isDaily: Bool
        switch target {
        case .dailyNote:
            relPath = dailyNoteRelativePath(vaultURL: vaultURL, date: date)
            isDaily = true
        case .inbox:
            let normalized = inboxRelativePath.trimmingCharacters(in: .whitespacesAndNewlines)
            let base = normalized.isEmpty ? "Inbox.md" : normalized
            relPath = base.hasSuffix(".md") ? base : "\(base).md"
            isDaily = false
        }

        let fileURL = try ensureNoteExists(vaultURL: vaultURL, relativePath: relPath, isDailyNote: isDaily, date: date)
        let existing = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        let entry = formatCaptureEntry(
            trimmed,
            prependTimestamp: prependTimestamp,
            timestampFormat: timestampFormat,
            date: date
        )
        let updated = Self.insertEntry(entry, into: existing, underHeading: heading)
        try updated.write(to: fileURL, atomically: true, encoding: .utf8)
        return (fileURL, relPath, entry)
    }

    public func formatCaptureEntry(
        _ text: String,
        prependTimestamp: Bool,
        timestampFormat: String,
        date: Date = Date()
    ) -> String {
        guard prependTimestamp else { return text }
        let ts = MomentDateFormatter.string(from: date, momentFormat: timestampFormat)
        let lines = text.components(separatedBy: .newlines)
        if lines.count <= 1 {
            return "- \(ts) \(text)"
        }
        let first = lines[0]
        let rest = lines.dropFirst().map { $0.isEmpty ? "" : "  \($0)" }.joined(separator: "\n")
        return "- \(ts) \(first)\n\(rest)"
    }

    /// Inserts an entry either at the end of a matching Markdown heading section or at EOF.
    public static func insertEntry(_ entry: String, into existing: String, underHeading heading: String) -> String {
        let targetHeading = heading.trimmingCharacters(in: .whitespacesAndNewlines)
        if targetHeading.isEmpty {
            if existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return entry + "\n"
            }
            let sep = existing.hasSuffix("\n") ? "" : "\n"
            return existing + sep + entry + "\n"
        }

        var lines = existing.components(separatedBy: "\n")
        // Remove trailing single empty element created by trailing newline so indices stay clean
        let hadTrailingNewline = existing.hasSuffix("\n")
        if hadTrailingNewline, lines.last == "" {
            lines.removeLast()
        }

        let targetLevel = headingLevel(of: targetHeading)
        if let headingIndex = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == targetHeading }) {
            // Find next heading of equal or higher priority (<= targetLevel)
            var insertAt = lines.count
            for idx in (headingIndex + 1)..<lines.count {
                let lvl = headingLevel(of: lines[idx])
                if lvl > 0 && (targetLevel == 0 || lvl <= targetLevel) {
                    insertAt = idx
                    break
                }
            }
            // Trim blank lines right before the next heading so new entry stays in section cleanly
            while insertAt > headingIndex + 1 && lines[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                insertAt -= 1
            }
            let entryLines = entry.components(separatedBy: "\n")
            lines.insert(contentsOf: entryLines, at: insertAt)
            return lines.joined(separator: "\n") + "\n"
        } else {
            // Heading doesn't exist yet: append heading + entry at EOF
            if !lines.isEmpty && !lines.last!.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.append("")
            }
            lines.append(targetHeading)
            lines.append(contentsOf: entry.components(separatedBy: "\n"))
            return lines.joined(separator: "\n") + "\n"
        }
    }

    private static func headingLevel(of line: String) -> Int {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        var count = 0
        for ch in trimmed {
            if ch == "#" { count += 1 } else { break }
        }
        guard count > 0, count <= 6 else { return 0 }
        let afterHashes = trimmed.dropFirst(count)
        return afterHashes.first == " " ? count : 0
    }

    // MARK: - Live Note Read/Write

    public func readNote(at url: URL) throws -> (content: String, modifiedAt: Date) {
        let content = try String(contentsOf: url, encoding: .utf8)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let mtime = (attrs?[.modificationDate] as? Date) ?? Date()
        return (content, mtime)
    }

    public func writeNote(content: String, to url: URL, expectedModifiedAt: Date?, force: Bool = false) throws -> Date {
        if !force, let expected = expectedModifiedAt,
           let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let currentMtime = attrs[.modificationDate] as? Date {
            // Allow 1 second tolerance for filesystem / iCloud timestamp rounding
            if currentMtime.timeIntervalSince(expected) > 1.5 {
                throw VaultError.externalConflict(currentMtime)
            }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.modificationDate] as? Date) ?? Date()
    }

    public func saveLiveNoteWithMerge(
        localContent: String,
        baseContent: String,
        to url: URL,
        expectedModifiedAt: Date?,
        force: Bool = false
    ) throws -> LiveNoteSaveResult {
        if !force, let expected = expectedModifiedAt,
           let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let currentMtime = attrs[.modificationDate] as? Date,
           currentMtime.timeIntervalSince(expected) > 1.5 {
            let diskContent = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            switch Self.mergeText(base: baseContent, local: localContent, remote: diskContent) {
            case .merged(let merged, let hadExternalChanges):
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try merged.write(to: url, atomically: true, encoding: .utf8)
                let updatedAttrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                let newMtime = (updatedAttrs?[.modificationDate] as? Date) ?? Date()
                return LiveNoteSaveResult(content: merged, modifiedAt: newMtime, mergedExternalChanges: hadExternalChanges)
            case .conflict(let keepBoth):
                throw VaultError.mergeConflict(diskModifiedAt: currentMtime, keepBothContent: keepBoth)
            }
        }

        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try localContent.write(to: url, atomically: true, encoding: .utf8)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let newMtime = (attrs?[.modificationDate] as? Date) ?? Date()
        return LiveNoteSaveResult(content: localContent, modifiedAt: newMtime, mergedExternalChanges: false)
    }

    // MARK: - 3-Way Line Merge

    private struct LineHunk {
        let baseRange: Range<Int>
        let replacement: [String]
    }

    public static func mergeText(base: String, local: String, remote: String) -> NoteMergeResult {
        if remote == base {
            return .merged(local, hadExternalChanges: false)
        }
        if local == base {
            return .merged(remote, hadExternalChanges: true)
        }
        if local == remote {
            return .merged(local, hadExternalChanges: true)
        }

        let baseLines = base.components(separatedBy: "\n")
        let localLines = local.components(separatedBy: "\n")
        let remoteLines = remote.components(separatedBy: "\n")

        let localHunks = extractHunks(from: baseLines, to: localLines)
        let remoteHunks = extractHunks(from: baseLines, to: remoteLines)

        var outputLines: [String] = []
        var hasConflict = false
        var baseCursor = 0
        var li = 0
        var ri = 0

        while li < localHunks.count || ri < remoteHunks.count {
            if li >= localHunks.count {
                let rh = remoteHunks[ri]
                if rh.baseRange.lowerBound > baseCursor {
                    outputLines.append(contentsOf: baseLines[baseCursor..<rh.baseRange.lowerBound])
                }
                outputLines.append(contentsOf: rh.replacement)
                baseCursor = rh.baseRange.upperBound
                ri += 1
            } else if ri >= remoteHunks.count {
                let lh = localHunks[li]
                if lh.baseRange.lowerBound > baseCursor {
                    outputLines.append(contentsOf: baseLines[baseCursor..<lh.baseRange.lowerBound])
                }
                outputLines.append(contentsOf: lh.replacement)
                baseCursor = lh.baseRange.upperBound
                li += 1
            } else {
                let lh = localHunks[li]
                let rh = remoteHunks[ri]

                if lh.baseRange == rh.baseRange && lh.replacement == rh.replacement {
                    if lh.baseRange.lowerBound > baseCursor {
                        outputLines.append(contentsOf: baseLines[baseCursor..<lh.baseRange.lowerBound])
                    }
                    outputLines.append(contentsOf: lh.replacement)
                    baseCursor = lh.baseRange.upperBound
                    li += 1
                    ri += 1
                } else if !hunksConflict(lh, rh) {
                    let takeLocal = lh.baseRange.lowerBound < rh.baseRange.lowerBound ||
                        (lh.baseRange.lowerBound == rh.baseRange.lowerBound && lh.baseRange.isEmpty && !rh.baseRange.isEmpty)
                    if takeLocal {
                        if lh.baseRange.lowerBound > baseCursor {
                            outputLines.append(contentsOf: baseLines[baseCursor..<lh.baseRange.lowerBound])
                        }
                        outputLines.append(contentsOf: lh.replacement)
                        baseCursor = lh.baseRange.upperBound
                        li += 1
                    } else {
                        if rh.baseRange.lowerBound > baseCursor {
                            outputLines.append(contentsOf: baseLines[baseCursor..<rh.baseRange.lowerBound])
                        }
                        outputLines.append(contentsOf: rh.replacement)
                        baseCursor = rh.baseRange.upperBound
                        ri += 1
                    }
                } else {
                    hasConflict = true
                    let conflictStart = min(lh.baseRange.lowerBound, rh.baseRange.lowerBound)
                    var conflictEnd = max(lh.baseRange.upperBound, rh.baseRange.upperBound)
                    var localGroup = [lh]
                    var remoteGroup = [rh]
                    li += 1
                    ri += 1

                    var extended = true
                    while extended {
                        extended = false
                        if li < localHunks.count && localHunks[li].baseRange.lowerBound < conflictEnd {
                            conflictEnd = max(conflictEnd, localHunks[li].baseRange.upperBound)
                            localGroup.append(localHunks[li])
                            li += 1
                            extended = true
                        }
                        if ri < remoteHunks.count && remoteHunks[ri].baseRange.lowerBound < conflictEnd {
                            conflictEnd = max(conflictEnd, remoteHunks[ri].baseRange.upperBound)
                            remoteGroup.append(remoteHunks[ri])
                            ri += 1
                            extended = true
                        }
                    }

                    if conflictStart > baseCursor {
                        outputLines.append(contentsOf: baseLines[baseCursor..<conflictStart])
                    }
                    let remoteBlock = applyHunks(remoteGroup, to: baseLines, range: conflictStart..<conflictEnd)
                    let localBlock = applyHunks(localGroup, to: baseLines, range: conflictStart..<conflictEnd)
                    outputLines.append(contentsOf: remoteBlock)
                    outputLines.append(contentsOf: localBlock)
                    baseCursor = conflictEnd
                }
            }
        }

        if baseCursor < baseLines.count {
            outputLines.append(contentsOf: baseLines[baseCursor..<baseLines.count])
        }

        let combined = outputLines.joined(separator: "\n")
        if hasConflict {
            return .conflict(keepBothPreview: combined)
        }
        return .merged(combined, hadExternalChanges: true)
    }

    private static func extractHunks(from baseLines: [String], to targetLines: [String]) -> [LineHunk] {
        let diff = targetLines.difference(from: baseLines)
        var removedBase = Set<Int>()
        var insertedTarget = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removedBase.insert(offset)
            case .insert(let offset, _, _): insertedTarget.insert(offset)
            }
        }
        let keptBase = (0..<baseLines.count).filter { !removedBase.contains($0) }
        let keptTarget = (0..<targetLines.count).filter { !insertedTarget.contains($0) }
        var hunks: [LineHunk] = []
        var prevBase = 0
        var prevTarget = 0
        for i in 0..<min(keptBase.count, keptTarget.count) {
            let bIdx = keptBase[i]
            let tIdx = keptTarget[i]
            if bIdx > prevBase || tIdx > prevTarget {
                hunks.append(LineHunk(baseRange: prevBase..<bIdx, replacement: Array(targetLines[prevTarget..<tIdx])))
            }
            prevBase = bIdx + 1
            prevTarget = tIdx + 1
        }
        if prevBase < baseLines.count || prevTarget < targetLines.count {
            hunks.append(LineHunk(baseRange: prevBase..<baseLines.count, replacement: Array(targetLines[prevTarget..<targetLines.count])))
        }
        return hunks
    }

    private static func hunksConflict(_ a: LineHunk, _ b: LineHunk) -> Bool {
        if a.baseRange.isEmpty && b.baseRange.isEmpty {
            return a.baseRange.lowerBound == b.baseRange.lowerBound
        }
        if a.baseRange.isEmpty {
            return b.baseRange.contains(a.baseRange.lowerBound)
        }
        if b.baseRange.isEmpty {
            return a.baseRange.contains(b.baseRange.lowerBound)
        }
        return a.baseRange.overlaps(b.baseRange)
    }

    private static func applyHunks(_ hunks: [LineHunk], to baseLines: [String], range: Range<Int>) -> [String] {
        var result: [String] = []
        var cursor = range.lowerBound
        for h in hunks {
            if h.baseRange.lowerBound > cursor {
                result.append(contentsOf: baseLines[cursor..<h.baseRange.lowerBound])
            }
            result.append(contentsOf: h.replacement)
            cursor = h.baseRange.upperBound
        }
        if cursor < range.upperBound {
            result.append(contentsOf: baseLines[cursor..<range.upperBound])
        }
        return result
    }

    public func createNote(vaultURL: URL, title: String, folder: String? = nil) throws -> NoteItem {
        let sanitized = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitized.isEmpty else { throw VaultError.invalidPath }

        let filename = sanitized.hasSuffix(".md") ? sanitized : "\(sanitized).md"
        let appCfg = loadObsidianAppConfig(vaultURL: vaultURL)
        let targetFolder = (folder ?? appCfg.newFileFolderPath).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let relPath = targetFolder.isEmpty ? filename : "\(targetFolder)/\(filename)"
        let url = vaultURL.appendingPathComponent(relPath)

        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try "".write(to: url, atomically: true, encoding: .utf8)
        }
        return NoteItem(relativePath: relPath, url: url, modifiedAt: Date())
    }

    // MARK: - Attachment / Image Saving

    public func resolveAttachmentDirectory(
        vaultURL: URL,
        currentNoteURL: URL?,
        overrideFolder: String
    ) -> URL {
        let configured: String
        let trimmedOverride = overrideFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedOverride.isEmpty {
            configured = trimmedOverride
        } else {
            let appCfg = loadObsidianAppConfig(vaultURL: vaultURL).attachmentFolderPath
                .trimmingCharacters(in: .whitespacesAndNewlines)
            configured = appCfg.isEmpty ? "Attachments" : appCfg
        }

        if configured == "/" {
            return vaultURL
        }
        if configured == "." {
            return currentNoteURL?.deletingLastPathComponent() ?? vaultURL
        }
        if configured.hasPrefix("./") {
            let sub = String(configured.dropFirst(2))
            let base = currentNoteURL?.deletingLastPathComponent() ?? vaultURL
            return base.appendingPathComponent(sub, isDirectory: true)
        }
        return vaultURL.appendingPathComponent(configured, isDirectory: true)
    }

    public func saveImageData(
        _ data: Data,
        fileExtension: String = "png",
        vaultURL: URL,
        currentNoteURL: URL?,
        overrideFolder: String
    ) throws -> String {
        try saveAttachmentData(
            data,
            originalFilename: nil,
            fileExtension: fileExtension,
            vaultURL: vaultURL,
            currentNoteURL: currentNoteURL,
            overrideFolder: overrideFolder
        )
    }

    public func saveAttachmentData(
        _ data: Data,
        originalFilename: String?,
        fileExtension: String = "png",
        vaultURL: URL,
        currentNoteURL: URL?,
        overrideFolder: String
    ) throws -> String {
        let dir = resolveAttachmentDirectory(
            vaultURL: vaultURL,
            currentNoteURL: currentNoteURL,
            overrideFolder: overrideFolder
        )
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let ext = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        let baseName: String
        let resolvedExt: String
        if let original = originalFilename?.trimmingCharacters(in: .whitespacesAndNewlines), !original.isEmpty {
            let url = URL(fileURLWithPath: original)
            let rawStem = url.deletingPathExtension().lastPathComponent
            let sanitizedStem = rawStem
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            baseName = sanitizedStem.isEmpty ? "Attachment" : sanitizedStem
            let origExt = url.pathExtension.lowercased()
            resolvedExt = origExt.isEmpty ? ext : origExt
        } else {
            let stamp = MomentDateFormatter.string(from: Date(), momentFormat: "YYYYMMDDHHmmss")
            baseName = "Pasted image \(stamp)"
            resolvedExt = ext.isEmpty ? "png" : ext
        }

        let makeFilename: (Int?) -> String = { counter in
            let suffix = counter.map { "-\($0)" } ?? ""
            return resolvedExt.isEmpty ? "\(baseName)\(suffix)" : "\(baseName)\(suffix).\(resolvedExt)"
        }

        var candidateName = makeFilename(nil)
        var targetURL = dir.appendingPathComponent(candidateName)
        var counter = 1
        while FileManager.default.fileExists(atPath: targetURL.path) {
            candidateName = makeFilename(counter)
            targetURL = dir.appendingPathComponent(candidateName)
            counter += 1
        }
        try data.write(to: targetURL, options: .atomic)
        return candidateName
    }

    // MARK: - Obsidian URI

    public func obsidianOpenURL(vaultName: String, relativePath: String) -> URL? {
        let withoutExt = (relativePath as NSString).deletingPathExtension
        var components = URLComponents()
        components.scheme = "obsidian"
        components.host = "open"
        components.queryItems = [
            URLQueryItem(name: "vault", value: vaultName),
            URLQueryItem(name: "file", value: withoutExt)
        ]
        return components.url
    }
}
