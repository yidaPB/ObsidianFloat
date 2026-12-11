import Foundation

public struct VaultInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let path: String

    public init(id: String, name: String, path: String) {
        self.id = id
        self.name = name
        self.path = path
    }

    public var url: URL {
        URL(fileURLWithPath: path, isDirectory: true)
    }
}

public struct NoteItem: Identifiable, Hashable, Sendable {
    public let id: String          // relative path inside vault, e.g. "日记/20261211.md"
    public let title: String       // filename without .md
    public let relativePath: String
    public let folderPath: String
    public let url: URL
    public let modifiedAt: Date

    public init(relativePath: String, url: URL, modifiedAt: Date) {
        self.id = relativePath
        self.relativePath = relativePath
        self.url = url
        self.modifiedAt = modifiedAt
        self.title = url.deletingPathExtension().lastPathComponent
        let dir = (relativePath as NSString).deletingLastPathComponent
        self.folderPath = dir == "." ? "" : dir
    }

    /// Name used inside [[wikilinks]] (basename without extension).
    public var wikilinkTarget: String { title }
}

public enum EditorMode: String, CaseIterable, Identifiable, Sendable {
    case quickCapture = "quickCapture"
    case liveNote = "liveNote"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .quickCapture: return "快速追加"
        case .liveNote: return "实时编辑"
        }
    }
}

public enum CaptureTarget: String, CaseIterable, Identifiable, Sendable {
    case dailyNote = "dailyNote"
    case inbox = "inbox"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .dailyNote: return "今日日记"
        case .inbox: return "收集箱"
        }
    }
}

public struct DailyNoteConfig: Equatable, Sendable {
    public var folder: String
    public var format: String
    public var templatePath: String?

    public static let `default` = DailyNoteConfig(
        folder: "",
        format: "YYYY-MM-DD",
        templatePath: nil
    )
}

public enum MomentDateFormatter {
    /// Converts common Moment.js format strings used by Obsidian Daily Notes
    /// (e.g. "YYYYMMDD", "YYYY-MM-DD", "YYYY/[W]ww") into a formatted date string.
    public static func string(from date: Date, momentFormat: String, locale: Locale = Locale(identifier: "zh_CN")) -> String {
        let appleFormat = convertMomentToUnicode(momentFormat)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = appleFormat
        return formatter.string(from: date)
    }

    static func convertMomentToUnicode(_ moment: String) -> String {
        // Order matters: match longest tokens first and preserve [literal] blocks.
        var result = ""
        var index = moment.startIndex

        let tokenMap: [(String, String)] = [
            ("YYYY", "yyyy"),
            ("YY", "yy"),
            ("MMMM", "MMMM"),
            ("MMM", "MMM"),
            ("MM", "MM"),
            ("M", "M"),
            ("DD", "dd"),
            ("D", "d"),
            ("dddd", "EEEE"),
            ("ddd", "EEE"),
            ("HH", "HH"),
            ("H", "H"),
            ("hh", "hh"),
            ("h", "h"),
            ("mm", "mm"),
            ("m", "m"),
            ("ss", "ss"),
            ("s", "s"),
            ("A", "a"),
            ("a", "a"),
            ("ww", "ww"),
            ("w", "w")
        ]

        while index < moment.endIndex {
            if moment[index] == "[" {
                if let closing = moment[moment.index(after: index)...].firstIndex(of: "]") {
                    let literal = String(moment[moment.index(after: index)..<closing])
                    let escaped = literal.replacingOccurrences(of: "'", with: "''")
                    result += "'\(escaped)'"
                    index = moment.index(after: closing)
                    continue
                }
            }

            let remaining = moment[index...]
            var matched = false
            for (mToken, uToken) in tokenMap {
                if remaining.hasPrefix(mToken) {
                    result += uToken
                    index = moment.index(index, offsetBy: mToken.count)
                    matched = true
                    break
                }
            }

            if !matched {
                let ch = moment[index]
                if ch.isLetter {
                    result += "'\(ch)'"
                } else if ch == "'" {
                    result += "''"
                } else {
                    result.append(ch)
                }
                index = moment.index(after: index)
            }
        }
        return result
    }
}
