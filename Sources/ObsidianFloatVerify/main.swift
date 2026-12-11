import Foundation
import ObsidianFloatCore

@main
struct ObsidianFloatVerify {
    static func main() async throws {
        var passed = 0

        func assertEqual<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
            if actual != expected {
                fputs("FAIL [\(label)]: expected '\(expected)', got '\(actual)'\n", stderr)
                exit(1)
            }
            passed += 1
        }

        func assertTrue(_ cond: Bool, _ label: String) {
            if !cond {
                fputs("FAIL [\(label)]\n", stderr)
                exit(1)
            }
            passed += 1
        }

        // 1. MomentDateFormatter
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 11
        comps.hour = 9
        comps.minute = 5
        let fixedDate = Calendar(identifier: .gregorian).date(from: comps)!

        assertEqual(MomentDateFormatter.string(from: fixedDate, momentFormat: "YYYYMMDD"), "20261211", "YYYYMMDD")
        assertEqual(MomentDateFormatter.string(from: fixedDate, momentFormat: "YYYY-MM-DD HH:mm"), "2026-12-11 09:05", "YYYY-MM-DD HH:mm")
        assertEqual(MomentDateFormatter.string(from: fixedDate, momentFormat: "YYYY/[Note]-MM"), "2026/Note-12", "escaped literal")

        // 2. Insert under existing heading
        let existing = """
        # Daily Note

        ## 随记
        - 09:00 第一条

        ## 总结
        - 完成
        """
        let inserted = VaultService.insertEntry("- 10:30 第二条", into: existing, underHeading: "## 随记")
        assertTrue(inserted.contains("- 09:00 第一条\n- 10:30 第二条"), "insert under existing heading")
        assertTrue(inserted.contains("## 总结\n- 完成"), "preserve next heading")

        // 3. Create missing heading
        let createdHeading = VaultService.insertEntry("- 10:30 新内容", into: "# Daily Note\n", underHeading: "## 随记")
        assertTrue(createdHeading.contains("## 随记\n- 10:30 新内容"), "create missing heading")

        // 4. End-to-end Temp Vault: Daily Note template + Quick Capture + Image save + Note indexing
        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("ObsidianFloatVerify-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempVault) }

        let obsidianDir = tempVault.appendingPathComponent(".obsidian", isDirectory: true)
        let templatesDir = tempVault.appendingPathComponent("Templates", isDirectory: true)
        try FileManager.default.createDirectory(at: obsidianDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: templatesDir, withIntermediateDirectories: true)

        let dailyJSON = """
        {
          "folder": "日记",
          "format": "YYYYMMDD",
          "template": "Templates/日记模板.md"
        }
        """
        try dailyJSON.write(to: obsidianDir.appendingPathComponent("daily-notes.json"), atomically: true, encoding: .utf8)
        try "# {{title}} ({{date}})\n\n## 随记\n".write(
            to: templatesDir.appendingPathComponent("日记模板.md"),
            atomically: true,
            encoding: .utf8
        )

        let service = VaultService()
        let result = try service.appendCapture(
            vaultURL: tempVault,
            target: .dailyNote,
            inboxRelativePath: "Inbox.md",
            heading: "## 随记",
            prependTimestamp: true,
            timestampFormat: "HH:mm",
            rawText: "边看文档边记一条想法 #灵感",
            date: fixedDate
        )
        assertEqual(result.relativePath, "日记/20261211.md", "daily note path")
        let noteContent = try String(contentsOf: result.fileURL, encoding: .utf8)
        assertTrue(noteContent.contains("# 20261211 (2026-12-11)"), "template date/title")
        assertTrue(noteContent.contains("## 随记\n- 09:05 边看文档边记一条想法 #灵感"), "capture appended under heading")

        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47])
        let imgName = try service.saveImageData(
            pngBytes,
            fileExtension: "png",
            vaultURL: tempVault,
            currentNoteURL: nil,
            overrideFolder: "Assets/Images"
        )
        assertTrue(
            FileManager.default.fileExists(atPath: tempVault.appendingPathComponent("Assets/Images/\(imgName)").path),
            "image saved to attachment folder"
        )

        // 4b. Empty inbox path fallback & generic file attachment
        let inboxRes = try service.appendCapture(
            vaultURL: tempVault,
            target: .inbox,
            inboxRelativePath: "   ",
            heading: "",
            prependTimestamp: false,
            timestampFormat: "HH:mm",
            rawText: "空路径回退测试",
            date: fixedDate
        )
        assertEqual(inboxRes.relativePath, "Inbox.md", "empty inbox path fallback")

        let pdfName = try service.saveAttachmentData(
            Data("%PDF-1.4".utf8),
            originalFilename: "参考资料.pdf",
            fileExtension: "pdf",
            vaultURL: tempVault,
            currentNoteURL: nil,
            overrideFolder: "Assets/Files"
        )
        assertEqual(pdfName, "参考资料.pdf", "preserve original attachment filename")
        assertTrue(
            FileManager.default.fileExists(atPath: tempVault.appendingPathComponent("Assets/Files/参考资料.pdf").path),
            "generic attachment saved"
        )

        // 5. Async Vault Indexing (notes + #tags)
        let indexResult = await service.indexVault(vaultURL: tempVault)
        assertTrue(indexResult.notes.contains(where: { $0.relativePath == "日记/20261211.md" }), "indexed daily note")
        assertTrue(indexResult.tags.contains("灵感"), "indexed CJK #tag")

        // 6. Live Note write + conflict guard
        let customNote = try service.createNote(vaultURL: tempVault, title: "阅读笔记")
        let mtime1 = try service.writeNote(content: "hello", to: customNote.url, expectedModifiedAt: nil)
        let readBack = try service.readNote(at: customNote.url)
        assertEqual(readBack.content, "hello", "live note read/write")

        // Simulate external modification 5 seconds later
        let futureDate = mtime1.addingTimeInterval(5)
        try FileManager.default.setAttributes([.modificationDate: futureDate], ofItemAtPath: customNote.url.path)
        do {
            _ = try service.writeNote(content: "overwrite", to: customNote.url, expectedModifiedAt: mtime1, force: false)
            assertTrue(false, "conflict detection should throw")
        } catch VaultError.externalConflict {
            passed += 1
        }

        // 7. Smart Conflict Resolution: false-positive mtime, 3-way auto-merge, and true conflict keep-both
        let baseDoc = "# 日记\n\n## 上午\n- 计划 A\n\n## 下午\n- 计划 B\n"
        try baseDoc.write(to: customNote.url, atomically: true, encoding: .utf8)
        let jitterBaseMtime = Date().addingTimeInterval(-10)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: customNote.url.path)
        let jitterRes = try service.saveLiveNoteWithMerge(
            localContent: baseDoc + "- 本地新增\n",
            baseContent: baseDoc,
            to: customNote.url,
            expectedModifiedAt: jitterBaseMtime
        )
        assertEqual(jitterRes.mergedExternalChanges, false, "ignore mtime jitter when remote == base")
        assertTrue(jitterRes.content.contains("- 本地新增"), "local edit saved on jitter")

        let remoteEdited = "# 日记\n\n## 上午\n- 计划 A（Obsidian 已更新）\n\n## 下午\n- 计划 B\n"
        let localEdited = "# 日记\n\n## 上午\n- 计划 A\n\n## 下午\n- 计划 B\n- 浮窗新增记录\n"
        try remoteEdited.write(to: customNote.url, atomically: true, encoding: .utf8)
        let mergeBaseMtime = Date().addingTimeInterval(-10)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: customNote.url.path)
        let autoMergeRes = try service.saveLiveNoteWithMerge(
            localContent: localEdited,
            baseContent: baseDoc,
            to: customNote.url,
            expectedModifiedAt: mergeBaseMtime
        )
        assertEqual(autoMergeRes.mergedExternalChanges, true, "3-way auto-merge should succeed")
        assertTrue(autoMergeRes.content.contains("Obsidian 已更新") && autoMergeRes.content.contains("浮窗新增记录"), "merged both non-overlapping edits")

        let remoteConflict = "# 日记\n\n## 上午\n- 计划 A（外部版）\n\n## 下午\n- 计划 B\n"
        let localConflict = "# 日记\n\n## 上午\n- 计划 A（本地版）\n\n## 下午\n- 计划 B\n"
        try remoteConflict.write(to: customNote.url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: customNote.url.path)
        do {
            _ = try service.saveLiveNoteWithMerge(
                localContent: localConflict,
                baseContent: baseDoc,
                to: customNote.url,
                expectedModifiedAt: mergeBaseMtime
            )
            assertTrue(false, "overlapping edit should throw mergeConflict")
        } catch VaultError.mergeConflict(_, let keepBoth) {
            assertTrue(keepBoth.contains("外部版") && keepBoth.contains("本地版"), "keepBoth preserves both conflicting lines")
        }

        print("ALL \(passed) VERIFICATION CHECKS PASSED")
    }
}
