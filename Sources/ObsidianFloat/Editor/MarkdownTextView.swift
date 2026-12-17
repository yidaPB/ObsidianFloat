import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MarkdownTextView: NSViewRepresentable {
    @Binding var text: String
    let documentKey: String
    let fontSize: Double
    let placeholder: String
    let onSubmitShortcut: () -> Void
    let onOpenQuickSwitcher: () -> Void
    let onSaveAttachment: (Data, String?, String) -> String?
    let autocompleteProvider: (AutocompleteTriggerKind, String) -> [AutocompleteMatch]
    let timestampProvider: () -> String

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let textView = FloatNSTextView()
        textView.delegate = context.coordinator
        textView.coordinator = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 12, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.font = NSFont.systemFont(ofSize: fontSize)
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlAccentColor
        textView.placeholderText = placeholder
        textView.registerForDraggedTypes([
            .fileURL,
            .png,
            .tiff,
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("public.heic")
        ])

        textView.string = text
        context.coordinator.lastDocumentKey = documentKey
        context.coordinator.applyHighlighting(to: textView, fontSize: fontSize)

        scrollView.documentView = textView
        context.coordinator.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? FloatNSTextView else { return }

        textView.placeholderText = placeholder
        let keyChanged = context.coordinator.lastDocumentKey != documentKey
        let fontChanged = abs(context.coordinator.lastFontSize - fontSize) > 0.1

        if keyChanged || (textView.string != text && !textView.hasMarkedText()) {
            let selected = textView.selectedRanges
            context.coordinator.isProgrammaticUpdate = true
            textView.string = text
            context.coordinator.isProgrammaticUpdate = false
            context.coordinator.lastDocumentKey = documentKey
            context.coordinator.lastFontSize = fontSize
            context.coordinator.applyHighlighting(to: textView, fontSize: fontSize)
            if keyChanged {
                let end = (text as NSString).length
                textView.setSelectedRange(NSRange(location: end, length: 0))
                textView.scrollToEndOfDocument(nil)
            } else {
                let maxLen = (text as NSString).length
                let clamped = selected.compactMap { val -> NSValue? in
                    let r = val.rangeValue
                    guard r.location <= maxLen else { return nil }
                    let len = min(r.length, maxLen - r.location)
                    return NSValue(range: NSRange(location: r.location, length: len))
                }
                if !clamped.isEmpty {
                    textView.selectedRanges = clamped
                }
            }
        } else if fontChanged {
            context.coordinator.lastFontSize = fontSize
            context.coordinator.applyHighlighting(to: textView, fontSize: fontSize)
        }
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownTextView
        weak var textView: FloatNSTextView?
        var lastDocumentKey: String = ""
        var lastFontSize: Double
        var isProgrammaticUpdate = false

        private let autocompleteController = AutocompleteWindowController()
        private var currentReplaceRange: NSRange?
        private var lastTextLength: Int = 0
        private var lastAutocompleteCheck: (location: Int, length: Int, prefix: String)?
        nonisolated(unsafe) private var focusObserver: NSObjectProtocol?
        nonisolated(unsafe) private var timestampObserver: NSObjectProtocol?

        init(_ parent: MarkdownTextView) {
            self.parent = parent
            self.lastFontSize = parent.fontSize
            super.init()

            focusObserver = NotificationCenter.default.addObserver(
                forName: .focusObsidianFloatEditor,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let tv = self?.textView else { return }
                    tv.window?.makeFirstResponder(tv)
                }
            }

            timestampObserver = NotificationCenter.default.addObserver(
                forName: .insertTimestampInEditor,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.insertTimestamp()
                }
            }
        }

        deinit {
            if let obs = focusObserver { NotificationCenter.default.removeObserver(obs) }
            if let obs = timestampObserver { NotificationCenter.default.removeObserver(obs) }
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate, let textView else { return }
            guard !textView.hasMarkedText() else { return }

            let newString = textView.string
            let newLen = (newString as NSString).length
            let delta = abs(newLen - lastTextLength)
            lastTextLength = newLen

            parent.text = newString
            if delta > 64 {
                applyHighlighting(to: textView, fontSize: parent.fontSize, targetRange: nil)
            } else {
                applyHighlighting(to: textView, fontSize: parent.fontSize, targetRange: textView.selectedRange())
            }
            updateAutocomplete(for: textView, force: true)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isProgrammaticUpdate, let textView else { return }
            guard !textView.hasMarkedText() else {
                lastAutocompleteCheck = nil
                autocompleteController.hide()
                return
            }
            guard autocompleteController.isVisible else { return }
            updateAutocomplete(for: textView, force: false)
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if textView.hasMarkedText() {
                return false
            }

            if autocompleteController.isVisible {
                switch commandSelector {
                case #selector(NSResponder.moveUp(_:)):
                    autocompleteController.state.moveSelection(delta: -1)
                    return true
                case #selector(NSResponder.moveDown(_:)):
                    autocompleteController.state.moveSelection(delta: 1)
                    return true
                case #selector(NSResponder.insertNewline(_:)),
                     #selector(NSResponder.insertTab(_:)):
                    if let selected = autocompleteController.state.selectedItem {
                        applyAutocompleteMatch(selected)
                        return true
                    }
                case #selector(NSResponder.cancelOperation(_:)):
                    autocompleteController.hide()
                    return true
                default:
                    break
                }
            }

            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)):
                return handleListContinuation(in: textView)
            case #selector(NSResponder.insertTab(_:)):
                return handleIndent(in: textView, indent: true)
            case #selector(NSResponder.insertBacktab(_:)):
                return handleIndent(in: textView, indent: false)
            default:
                return false
            }
        }

        // MARK: - Shortcuts & Actions

        func handleKeyEquivalent(_ event: NSEvent) -> Bool {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.contains(.command) else { return false }

            // Cmd + Return -> Quick Capture submit
            if event.keyCode == 36 && !flags.contains(.shift) {
                parent.onSubmitShortcut()
                return true
            }

            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if chars == "t" && !flags.contains(.shift) {
                insertTimestamp()
                return true
            }
            if chars == "l" && flags.contains(.shift) {
                toggleCheckboxOnCurrentLine()
                return true
            }
            return false
        }

        func insertTimestamp() {
            guard let textView else { return }
            let stamp = parent.timestampProvider() + " "
            let range = textView.selectedRange()
            if textView.shouldChangeText(in: range, replacementString: stamp) {
                textView.replaceCharacters(in: range, with: stamp)
                textView.didChangeText()
            }
        }

        func toggleCheckboxOnCurrentLine() {
            guard let textView else { return }
            let ns = textView.string as NSString
            let sel = textView.selectedRange()
            let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
            let hasTrailingNewline = ns.substring(with: lineRange).hasSuffix("\n")
            let contentRange = NSRange(
                location: lineRange.location,
                length: lineRange.length - (hasTrailingNewline ? 1 : 0)
            )
            let line = ns.substring(with: contentRange)

            let updated: String
            if let r = line.range(of: "- [ ] ") {
                updated = line.replacingCharacters(in: r, with: "- [x] ")
            } else if let r = line.range(of: "- [x] ") ?? line.range(of: "- [X] ") {
                updated = line.replacingCharacters(in: r, with: "- [ ] ")
            } else if let r = line.range(of: "- ") {
                updated = line.replacingCharacters(in: r, with: "- [ ] ")
            } else {
                updated = "- [ ] " + line
            }

            if textView.shouldChangeText(in: contentRange, replacementString: updated) {
                textView.replaceCharacters(in: contentRange, with: updated)
                textView.didChangeText()
                let delta = (updated as NSString).length - contentRange.length
                let targetLoc = min(
                    max(contentRange.location, sel.location + delta),
                    contentRange.location + (updated as NSString).length
                )
                textView.setSelectedRange(NSRange(location: targetLoc, length: 0))
            }
        }

        // MARK: - Image & File Paste / Drop

        func handlePasteAttachmentIfPresent() -> Bool {
            let pb = NSPasteboard.general

            // 1. Copied files from Finder / WeChat / other apps (NSURL or legacy NSFilenamesPboardType)
            if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
                let fileURLs = urls.filter { Self.isRegularFile($0) }
                if !fileURLs.isEmpty {
                    var inserted = false
                    for url in fileURLs {
                        if let data = try? Data(contentsOf: url) {
                            insertSavedAttachment(data: data, originalFilename: url.lastPathComponent, ext: url.pathExtension)
                            inserted = true
                        }
                    }
                    if inserted { return true }
                }
            }

            if let paths = pb.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] {
                let fileURLs = paths.map { URL(fileURLWithPath: $0) }.filter { Self.isRegularFile($0) }
                if !fileURLs.isEmpty {
                    var inserted = false
                    for url in fileURLs {
                        if let data = try? Data(contentsOf: url) {
                            insertSavedAttachment(data: data, originalFilename: url.lastPathComponent, ext: url.pathExtension)
                            inserted = true
                        }
                    }
                    if inserted { return true }
                }
            }

            // 2. If raw PNG/JPEG/HEIC/GIF/WebP is on the pasteboard (e.g. WeChat screenshot), always treat as image
            if let (imgData, ext) = Self.extractDirectImageData(from: pb) {
                insertSavedAttachment(data: imgData, originalFilename: nil, ext: ext)
                return true
            }

            // 3. TIFF / NSImage / RTFD attachment: only prefer text when RTF has real non-empty text (e.g. Word/Excel)
            let plainText = pb.string(forType: .string)?
                .replacingOccurrences(of: "\u{FFFC}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hasRTF = pb.data(forType: .rtf) != nil
            let preferText = hasRTF && !plainText.isEmpty

            if !preferText {
                if let (imgData, ext) = Self.extractFallbackImageData(from: pb) {
                    insertSavedAttachment(data: imgData, originalFilename: nil, ext: ext)
                    return true
                }
                if let rtfdData = pb.data(forType: .rtfd),
                   let (attData, origName, ext) = Self.extractAttachmentFromRTFD(rtfdData) {
                    insertSavedAttachment(data: attData, originalFilename: origName, ext: ext)
                    return true
                }
            }
            return false
        }

        func handleDroppedFiles(_ urls: [URL]) -> Bool {
            let fileURLs = urls.filter { Self.isRegularFile($0) }
            guard !fileURLs.isEmpty else { return false }
            var inserted = false
            for url in fileURLs {
                if let data = try? Data(contentsOf: url) {
                    insertSavedAttachment(data: data, originalFilename: url.lastPathComponent, ext: url.pathExtension)
                    inserted = true
                }
            }
            return inserted
        }

        func handleDroppedImageData(_ data: Data, ext: String) -> Bool {
            insertSavedAttachment(data: data, originalFilename: nil, ext: ext)
            return true
        }

        private func insertSavedAttachment(data: Data, originalFilename: String?, ext: String) {
            guard let textView, let filename = parent.onSaveAttachment(data, originalFilename, ext) else { return }
            let embed = "![[\(filename)]]"
            let range = textView.selectedRange()
            if textView.shouldChangeText(in: range, replacementString: embed) {
                textView.replaceCharacters(in: range, with: embed)
                textView.didChangeText()
            }
        }

        private static func isRegularFile(_ url: URL) -> Bool {
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
        }

        private static func extractDirectImageData(from pb: NSPasteboard) -> (Data, String)? {
            let directTypes: [(NSPasteboard.PasteboardType, String)] = [
                (.png, "png"),
                (NSPasteboard.PasteboardType("public.jpeg"), "jpg"),
                (NSPasteboard.PasteboardType("public.heic"), "heic"),
                (NSPasteboard.PasteboardType("com.compuserve.gif"), "gif"),
                (NSPasteboard.PasteboardType("org.webmproject.webp"), "webp")
            ]
            for (type, ext) in directTypes {
                if let data = pb.data(forType: type) {
                    return (data, ext)
                }
                if let items = pb.pasteboardItems {
                    for item in items {
                        if let data = item.data(forType: type) {
                            return (data, ext)
                        }
                    }
                }
            }
            return nil
        }

        private static func extractFallbackImageData(from pb: NSPasteboard) -> (Data, String)? {
            if let tiffData = pb.data(forType: .tiff),
               let rep = NSBitmapImageRep(data: tiffData),
               let pngData = rep.representation(using: .png, properties: [:]) {
                return (pngData, "png")
            }
            if let items = pb.pasteboardItems {
                for item in items {
                    if let tiffData = item.data(forType: .tiff),
                       let rep = NSBitmapImageRep(data: tiffData),
                       let pngData = rep.representation(using: .png, properties: [:]) {
                        return (pngData, "png")
                    }
                }
            }
            if let image = NSImage(pasteboard: pb),
               let tiff = image.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let pngData = rep.representation(using: .png, properties: [:]) {
                return (pngData, "png")
            }
            return nil
        }

        private static func extractAttachmentFromRTFD(_ rtfdData: Data) -> (Data, String?, String)? {
            guard let attrStr = NSAttributedString(rtfd: rtfdData, documentAttributes: nil) else {
                return nil
            }
            var extracted: (Data, String?, String)?
            let fullRange = NSRange(location: 0, length: attrStr.length)
            attrStr.enumerateAttribute(.attachment, in: fullRange, options: []) { value, _, stop in
                guard let attachment = value as? NSTextAttachment else { return }
                if let wrapper = attachment.fileWrapper,
                   let data = wrapper.regularFileContents {
                    let name = wrapper.preferredFilename ?? wrapper.filename
                    let ext = name.map { URL(fileURLWithPath: $0).pathExtension } ?? "png"
                    extracted = (data, name, ext.isEmpty ? "png" : ext)
                    stop.pointee = true
                } else if let image = attachment.image,
                          let tiff = image.tiffRepresentation,
                          let rep = NSBitmapImageRep(data: tiff),
                          let pngData = rep.representation(using: .png, properties: [:]) {
                    extracted = (pngData, nil, "png")
                    stop.pointee = true
                }
            }
            return extracted
        }

        // MARK: - List Continuation & Indentation

        private static let listPrefixPatterns: [(regex: NSRegularExpression, nextPrefix: (String) -> String)] = [
            (try! NSRegularExpression(pattern: #"^(\s*)- \[[ xX]\] (.*)$"#), { indent in "\(indent)- [ ] " }),
            (try! NSRegularExpression(pattern: #"^(\s*)- (.*)$"#), { indent in "\(indent)- " }),
            (try! NSRegularExpression(pattern: #"^(\s*)\* (.*)$"#), { indent in "\(indent)* " }),
            (try! NSRegularExpression(pattern: #"^(\s*)> (.*)$"#), { indent in "\(indent)> " })
        ]
        private static let numberedListRegex = try! NSRegularExpression(pattern: #"^(\s*)(\d+)\. (.*)$"#)

        private func handleListContinuation(in textView: NSTextView) -> Bool {
            let sel = textView.selectedRange()
            guard sel.length == 0 else { return false }
            let ns = textView.string as NSString
            let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
            let rawLine = ns.substring(with: lineRange)
            let hasNewline = rawLine.hasSuffix("\n")
            let lineContent = hasNewline ? String(rawLine.dropLast()) : rawLine
            let nsLine = lineContent as NSString
            let offsetInLine = sel.location - lineRange.location

            for (regex, makeNext) in Self.listPrefixPatterns {
                if let match = regex.firstMatch(in: lineContent, range: NSRange(location: 0, length: nsLine.length)) {
                    let indent = nsLine.substring(with: match.range(at: 1))
                    let bodyRange = match.range(at: 2)
                    let body = nsLine.substring(with: bodyRange)
                    if body.trimmingCharacters(in: .whitespaces).isEmpty {
                        // Exit list: clear current empty prefix
                        let replaceRange = NSRange(location: lineRange.location, length: nsLine.length)
                        if textView.shouldChangeText(in: replaceRange, replacementString: "") {
                            textView.replaceCharacters(in: replaceRange, with: "")
                            textView.didChangeText()
                        }
                        return true
                    } else if offsetInLine >= bodyRange.location {
                        let insertion = "\n" + makeNext(indent)
                        if textView.shouldChangeText(in: sel, replacementString: insertion) {
                            textView.replaceCharacters(in: sel, with: insertion)
                            textView.didChangeText()
                        }
                        return true
                    }
                }
            }

            // Numbered list: 1. item (supports mid-line split + auto-renumbering subsequent items)
            if let match = Self.numberedListRegex.firstMatch(in: lineContent, range: NSRange(location: 0, length: nsLine.length)) {
                let indent = nsLine.substring(with: match.range(at: 1))
                let num = Int(nsLine.substring(with: match.range(at: 2))) ?? 1
                let bodyRange = match.range(at: 3)
                let body = nsLine.substring(with: bodyRange)
                if body.trimmingCharacters(in: .whitespaces).isEmpty {
                    let replaceRange = NSRange(location: lineRange.location, length: nsLine.length)
                    if textView.shouldChangeText(in: replaceRange, replacementString: "") {
                        textView.replaceCharacters(in: replaceRange, with: "")
                        textView.didChangeText()
                    }
                    return true
                } else if offsetInLine >= bodyRange.location {
                    let newPrefix = "\n\(indent)\(num + 1). "
                    let tailOnCurrentLine = nsLine.substring(from: offsetInLine)
                    let currentLineEnd = lineRange.location + lineRange.length

                    // Collect consecutive numbered list items with the same indent to renumber them
                    var scanPos = currentLineEnd
                    var expectedNum = num + 2
                    var renumberedTail = ""
                    var extendedEnd = currentLineEnd

                    while scanPos < ns.length {
                        let nextLineRange = ns.lineRange(for: NSRange(location: scanPos, length: 0))
                        let nextRaw = ns.substring(with: nextLineRange)
                        let nextHasNL = nextRaw.hasSuffix("\n")
                        let nextContent = nextHasNL ? String(nextRaw.dropLast()) : nextRaw
                        let nextNS = nextContent as NSString

                        guard let nextMatch = Self.numberedListRegex.firstMatch(
                            in: nextContent,
                            range: NSRange(location: 0, length: nextNS.length)
                        ) else {
                            break
                        }
                        let nextIndent = nextNS.substring(with: nextMatch.range(at: 1))
                        guard nextIndent == indent else { break }

                        let nextBody = nextNS.substring(with: nextMatch.range(at: 3))
                        renumberedTail += "\(indent)\(expectedNum). \(nextBody)" + (nextHasNL ? "\n" : "")
                        expectedNum += 1
                        extendedEnd = nextLineRange.location + nextLineRange.length
                        scanPos = extendedEnd
                    }

                    let replaceRange = NSRange(location: sel.location, length: extendedEnd - sel.location)
                    let replacement = newPrefix + tailOnCurrentLine + (hasNewline ? "\n" : "") + renumberedTail
                    if textView.shouldChangeText(in: replaceRange, replacementString: replacement) {
                        textView.replaceCharacters(in: replaceRange, with: replacement)
                        let newCaret = sel.location + (newPrefix as NSString).length
                        textView.setSelectedRange(NSRange(location: newCaret, length: 0))
                        textView.didChangeText()
                    }
                    return true
                }
            }

            return false
        }

        private func handleIndent(in textView: NSTextView, indent: Bool) -> Bool {
            let sel = textView.selectedRange()
            let ns = textView.string as NSString
            let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
            let line = ns.substring(with: lineRange)
            let isList = line.range(of: #"^\s*(?:[-*]|\d+\.|>)\s"#, options: .regularExpression) != nil

            if !indent || isList || sel.length > 0 {
                let fullRange = ns.lineRange(for: sel)
                let block = ns.substring(with: fullRange)
                let lines = block.components(separatedBy: "\n")
                var delta = 0
                let transformed = lines.enumerated().map { idx, l -> String in
                    if idx == lines.count - 1 && l.isEmpty && block.hasSuffix("\n") {
                        return l
                    }
                    if indent {
                        delta += 2
                        return "  " + l
                    } else if l.hasPrefix("  ") {
                        delta -= 2
                        return String(l.dropFirst(2))
                    } else if l.hasPrefix("\t") {
                        delta -= 1
                        return String(l.dropFirst(1))
                    }
                    return l
                }.joined(separator: "\n")

                if textView.shouldChangeText(in: fullRange, replacementString: transformed) {
                    textView.replaceCharacters(in: fullRange, with: transformed)
                    textView.didChangeText()
                    if sel.length > 0 {
                        let newLen = max(0, (transformed as NSString).length - (block.hasSuffix("\n") ? 1 : 0))
                        textView.setSelectedRange(NSRange(location: fullRange.location, length: newLen))
                    } else {
                        let newLoc = max(fullRange.location, sel.location + (indent ? 2 : max(-2, delta)))
                        textView.setSelectedRange(NSRange(location: min(newLoc, (textView.string as NSString).length), length: 0))
                    }
                }
                return true
            }
            return false
        }

        // MARK: - Autocomplete

        private func updateAutocomplete(for textView: NSTextView, force: Bool) {
            let sel = textView.selectedRange()
            guard sel.length == 0 else {
                lastAutocompleteCheck = nil
                autocompleteController.hide()
                return
            }

            let ns = textView.string as NSString
            let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
            let prefixLen = sel.location - lineRange.location
            guard prefixLen > 0 else {
                lastAutocompleteCheck = nil
                autocompleteController.hide()
                return
            }
            let prefix = ns.substring(with: NSRange(location: lineRange.location, length: prefixLen))
            if !force, let last = lastAutocompleteCheck,
               last.location == sel.location && last.length == ns.length && last.prefix == prefix {
                return
            }
            lastAutocompleteCheck = (sel.location, ns.length, prefix)

            // 1. Check [[wikilink
            if let openRange = prefix.range(of: "[[", options: .backwards) {
                let afterOpen = String(prefix[openRange.upperBound...])
                if !afterOpen.contains("]]") && !afterOpen.contains("\n") {
                    let utf16Offset = prefix[..<openRange.lowerBound].utf16.count
                    let replaceLoc = lineRange.location + utf16Offset
                    let replaceRange = NSRange(location: replaceLoc, length: sel.location - replaceLoc)
                    let matches = parent.autocompleteProvider(.wikilink, afterOpen)
                    showAutocomplete(matches: matches, kind: .wikilink, replaceRange: replaceRange, textView: textView)
                    return
                }
            }

            // 2. Check #tag
            if let hashRange = prefix.range(of: "#", options: .backwards) {
                let beforeHashOK = hashRange.lowerBound == prefix.startIndex ||
                    prefix[prefix.index(before: hashRange.lowerBound)].isWhitespace
                let afterHash = String(prefix[hashRange.upperBound...])
                if beforeHashOK && !afterHash.contains(where: { $0.isWhitespace }) {
                    let utf16Offset = prefix[..<hashRange.lowerBound].utf16.count
                    let replaceLoc = lineRange.location + utf16Offset
                    let replaceRange = NSRange(location: replaceLoc, length: sel.location - replaceLoc)
                    let matches = parent.autocompleteProvider(.tag, afterHash)
                    showAutocomplete(matches: matches, kind: .tag, replaceRange: replaceRange, textView: textView)
                    return
                }
            }

            autocompleteController.hide()
        }

        private func showAutocomplete(
            matches: [AutocompleteMatch],
            kind: AutocompleteTriggerKind,
            replaceRange: NSRange,
            textView: NSTextView
        ) {
            guard !matches.isEmpty else {
                autocompleteController.hide()
                return
            }
            currentReplaceRange = replaceRange
            let selLoc = textView.selectedRange().location
            var actual = NSRange()
            var screenRect = textView.firstRect(forCharacterRange: NSRange(location: selLoc, length: 0), actualRange: &actual)
            if screenRect == .zero && selLoc > 0 {
                screenRect = textView.firstRect(forCharacterRange: NSRange(location: selLoc - 1, length: 1), actualRange: &actual)
            }
            if screenRect == .zero, let win = textView.window {
                let localPt = NSPoint(x: textView.textContainerInset.width + 12, y: textView.textContainerInset.height + 24)
                let winPt = textView.convert(localPt, to: nil)
                let scrPt = win.convertPoint(toScreen: winPt)
                screenRect = NSRect(origin: scrPt, size: NSSize(width: 2, height: 18))
            }
            autocompleteController.show(
                items: matches,
                kind: kind,
                caretScreenRect: screenRect,
                parentWindow: textView.window
            ) { [weak self] match in
                self?.applyAutocompleteMatch(match)
            }
        }

        private func applyAutocompleteMatch(_ match: AutocompleteMatch) {
            guard let textView, var replaceRange = currentReplaceRange else { return }
            let ns = textView.string as NSString

            // If user already has auto-closed "]]" right after cursor for wikilinks, consume it
            var replacement = match.insertText
            if match.kind == .wikilink {
                let afterCursor = replaceRange.location + replaceRange.length
                if afterCursor + 2 <= ns.length && ns.substring(with: NSRange(location: afterCursor, length: 2)) == "]]" {
                    replaceRange.length += 2
                }
            } else {
                replacement += " "
            }

            lastAutocompleteCheck = nil
            if textView.shouldChangeText(in: replaceRange, replacementString: replacement) {
                textView.replaceCharacters(in: replaceRange, with: replacement)
                textView.didChangeText()
            }
            autocompleteController.hide()
            currentReplaceRange = nil
        }

        // MARK: - Lightweight Markdown Syntax Highlighting

        private static let headingRegex = try! NSRegularExpression(pattern: #"^#{1,6}\s+.*$"#, options: [.anchorsMatchLines])
        private static let blockquoteRegex = try! NSRegularExpression(pattern: #"^>\s.*$"#, options: [.anchorsMatchLines])
        private static let boldRegex = try! NSRegularExpression(pattern: #"\*\*([^\*\n]+)\*\*"#, options: [])
        private static let inlineCodeRegex = try! NSRegularExpression(pattern: #"`([^`\n]+)`"#, options: [])
        private static let wikilinkRegex = try! NSRegularExpression(pattern: #"!?\[\[([^\[\]\n]+)\]\]"#, options: [])
        private static let tagRegex = try! NSRegularExpression(pattern: #"(?:^|\s)(#[A-Za-z0-9_\-\u4e00-\u9fff/]+)"#, options: [.anchorsMatchLines])
        private static let checkboxRegex = try! NSRegularExpression(pattern: #"^\s*- \[[ xX]\]"#, options: [.anchorsMatchLines])

        func applyHighlighting(to textView: NSTextView, fontSize: Double, targetRange: NSRange? = nil) {
            guard let storage = textView.textStorage else { return }
            let str = textView.string
            let ns = str as NSString
            lastTextLength = ns.length
            guard ns.length > 0 else {
                textView.typingAttributes = [
                    .font: NSFont.systemFont(ofSize: fontSize),
                    .foregroundColor: NSColor.labelColor
                ]
                return
            }

            let scopeRange: NSRange
            if let targetRange {
                let clampedLoc = min(max(0, targetRange.location), ns.length)
                let clampedLen = min(max(0, targetRange.length), ns.length - clampedLoc)
                scopeRange = ns.lineRange(for: NSRange(location: clampedLoc, length: clampedLen))
            } else {
                scopeRange = NSRange(location: 0, length: ns.length)
            }
            guard scopeRange.length > 0 else { return }

            let baseFont = NSFont.systemFont(ofSize: fontSize)
            let boldFont = NSFont.boldSystemFont(ofSize: fontSize)
            let monoFont = NSFont.monospacedSystemFont(ofSize: max(11, fontSize - 1), weight: .regular)

            storage.beginEditing()
            storage.setAttributes([
                .font: baseFont,
                .foregroundColor: NSColor.labelColor
            ], range: scopeRange)

            // Headings
            Self.applyRegex(Self.headingRegex, in: scopeRange, to: str, storage: storage) { matchRange in
                let line = ns.substring(with: matchRange)
                let hashes = line.prefix(while: { $0 == "#" }).count
                let sizeBoost: CGFloat = hashes == 1 ? 4 : (hashes == 2 ? 2.5 : 1)
                return [
                    .font: NSFont.boldSystemFont(ofSize: fontSize + sizeBoost),
                    .foregroundColor: NSColor.labelColor
                ]
            }

            // Blockquotes
            Self.applyRegex(Self.blockquoteRegex, in: scopeRange, to: str, storage: storage) { _ in
                [.foregroundColor: NSColor.secondaryLabelColor]
            }

            // Bold **text**
            Self.applyRegex(Self.boldRegex, in: scopeRange, to: str, storage: storage) { _ in
                [.font: boldFont]
            }

            // Inline code `code`
            Self.applyRegex(Self.inlineCodeRegex, in: scopeRange, to: str, storage: storage) { _ in
                [
                    .font: monoFont,
                    .backgroundColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.18)
                ]
            }

            // Wikilinks [[...]] and ![[...]]
            Self.applyRegex(Self.wikilinkRegex, in: scopeRange, to: str, storage: storage) { _ in
                [
                    .foregroundColor: NSColor.systemPurple,
                    .backgroundColor: NSColor.systemPurple.withAlphaComponent(0.08)
                ]
            }

            // Tags #tag
            Self.applyRegex(Self.tagRegex, in: scopeRange, to: str, storage: storage, captureGroup: 1) { _ in
                [.foregroundColor: NSColor.systemTeal]
            }

            // Checkboxes - [ ] / - [x]
            Self.applyRegex(Self.checkboxRegex, in: scopeRange, to: str, storage: storage) { _ in
                [
                    .font: monoFont,
                    .foregroundColor: NSColor.controlAccentColor
                ]
            }

            storage.endEditing()
            textView.typingAttributes = [
                .font: baseFont,
                .foregroundColor: NSColor.labelColor
            ]
        }

        private static func applyRegex(
            _ regex: NSRegularExpression,
            in range: NSRange,
            to string: String,
            storage: NSTextStorage,
            captureGroup: Int = 0,
            attributes: (NSRange) -> [NSAttributedString.Key: Any]
        ) {
            for match in regex.matches(in: string, range: range) {
                guard captureGroup < match.numberOfRanges else { continue }
                let matchRange = match.range(at: captureGroup)
                if matchRange.location != NSNotFound && matchRange.length > 0 {
                    storage.addAttributes(attributes(matchRange), range: matchRange)
                }
            }
        }
    }
}

final class FloatNSTextView: NSTextView {
    weak var coordinator: MarkdownTextView.Coordinator?
    var placeholderText: String = "" {
        didSet { needsDisplay = true }
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override var needsPanelToBecomeKey: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if let panel = window as? FloatingPanel, !panel.isKeyWindow {
            panel.prepareToAcquireKey()
            panel.makeKeyAndOrderFront(nil)
        }
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderText.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 14),
                .foregroundColor: NSColor.placeholderTextColor
            ]
            let inset = textContainerInset
            let padding = textContainer?.lineFragmentPadding ?? 5
            let rect = NSRect(
                x: inset.width + padding,
                y: inset.height,
                width: bounds.width - (inset.width + padding) * 2,
                height: bounds.height - inset.height * 2
            )
            (placeholderText as NSString).draw(in: rect, withAttributes: attrs)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "v" {
            paste(nil)
            return true
        }
        if let coordinator, coordinator.handleKeyEquivalent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func paste(_ sender: Any?) {
        if let coordinator, coordinator.handlePasteAttachmentIfPresent() {
            return
        }
        super.paste(sender)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let pb = sender.draggingPasteboard
        if pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ||
            pb.canReadObject(forClasses: [NSImage.self], options: nil) ||
            pb.data(forType: .png) != nil ||
            pb.data(forType: .tiff) != nil {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let coordinator, coordinator.handleDroppedFiles(urls) {
            return true
        }
        if let png = pb.data(forType: .png), let coordinator {
            return coordinator.handleDroppedImageData(png, ext: "png")
        }
        if let jpeg = pb.data(forType: NSPasteboard.PasteboardType("public.jpeg")), let coordinator {
            return coordinator.handleDroppedImageData(jpeg, ext: "jpg")
        }
        if let tiff = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]),
           let coordinator {
            return coordinator.handleDroppedImageData(png, ext: "png")
        }
        if let image = NSImage(pasteboard: pb),
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]),
           let coordinator {
            return coordinator.handleDroppedImageData(png, ext: "png")
        }
        return super.performDragOperation(sender)
    }
}
