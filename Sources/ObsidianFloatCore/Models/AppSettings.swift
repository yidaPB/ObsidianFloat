import Foundation
import Carbon

@MainActor
public final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let selectedVaultPath = "selectedVaultPath"
        static let hasConfirmedVault = "hasConfirmedVault"
        static let editorMode = "editorMode"
        static let captureTarget = "captureTarget"
        static let inboxRelativePath = "inboxRelativePath"
        static let dailyNoteHeading = "dailyNoteHeading"
        static let prependTimestampOnCapture = "prependTimestampOnCapture"
        static let timestampFormat = "timestampFormat"
        static let attachmentFolderOverride = "attachmentFolderOverride"
        static let windowOpacity = "windowOpacity"
        static let isPinned = "isPinned"
        static let fontSize = "fontSize"
        static let hotkeyKeyCode = "hotkeyKeyCode"
        static let hotkeyModifiers = "hotkeyModifiers"
        static let collapseHotkeyKeyCode = "collapseHotkeyKeyCode"
        static let collapseHotkeyModifiers = "collapseHotkeyModifiers"
        static let lastLiveNotePath = "lastLiveNotePath"
        static let lastWindowFrame = "lastWindowFrame"
        static let collapsedEdge = "collapsedEdge"
        static let collapsedYFraction = "collapsedYFraction"
    }

    @Published public var selectedVaultPath: String {
        didSet { defaults.set(selectedVaultPath, forKey: Keys.selectedVaultPath) }
    }

    @Published public var hasConfirmedVault: Bool {
        didSet { defaults.set(hasConfirmedVault, forKey: Keys.hasConfirmedVault) }
    }

    @Published public var editorMode: EditorMode {
        didSet { defaults.set(editorMode.rawValue, forKey: Keys.editorMode) }
    }

    @Published public var captureTarget: CaptureTarget {
        didSet { defaults.set(captureTarget.rawValue, forKey: Keys.captureTarget) }
    }

    @Published public var inboxRelativePath: String {
        didSet { defaults.set(inboxRelativePath, forKey: Keys.inboxRelativePath) }
    }

    /// Optional heading under which Quick Capture appends entries, e.g. "## 随记". Empty means append to EOF.
    @Published public var dailyNoteHeading: String {
        didSet { defaults.set(dailyNoteHeading, forKey: Keys.dailyNoteHeading) }
    }

    @Published public var prependTimestampOnCapture: Bool {
        didSet { defaults.set(prependTimestampOnCapture, forKey: Keys.prependTimestampOnCapture) }
    }

    @Published public var timestampFormat: String {
        didSet { defaults.set(timestampFormat, forKey: Keys.timestampFormat) }
    }

    /// When empty, uses `.obsidian/app.json`'s `attachmentFolderPath`, falling back to `Attachments`.
    @Published public var attachmentFolderOverride: String {
        didSet { defaults.set(attachmentFolderOverride, forKey: Keys.attachmentFolderOverride) }
    }

    @Published public var windowOpacity: Double {
        didSet {
            defaults.set(windowOpacity, forKey: Keys.windowOpacity)
            onWindowSettingsDidChange?()
        }
    }

    @Published public var isPinned: Bool {
        didSet {
            defaults.set(isPinned, forKey: Keys.isPinned)
            onWindowSettingsDidChange?()
        }
    }

    @Published public var fontSize: Double {
        didSet { defaults.set(fontSize, forKey: Keys.fontSize) }
    }

    /// Carbon virtual keyCode (default: Space = 49) with Option+Shift (`optionKey | shiftKey`).
    @Published public var hotkeyKeyCode: UInt32 {
        didSet { defaults.set(Int(hotkeyKeyCode), forKey: Keys.hotkeyKeyCode) }
    }

    @Published public var hotkeyModifiers: UInt32 {
        didSet { defaults.set(Int(hotkeyModifiers), forKey: Keys.hotkeyModifiers) }
    }

    /// Carbon virtual keyCode for Collapse/Expand toggle (default: M = 46) with Option+Shift.
    @Published public var collapseHotkeyKeyCode: UInt32 {
        didSet { defaults.set(Int(collapseHotkeyKeyCode), forKey: Keys.collapseHotkeyKeyCode) }
    }

    @Published public var collapseHotkeyModifiers: UInt32 {
        didSet { defaults.set(Int(collapseHotkeyModifiers), forKey: Keys.collapseHotkeyModifiers) }
    }

    public var onWindowSettingsDidChange: (() -> Void)?
    public var onHotkeyDidChange: (() -> Void)?
    public var onCollapseHotkeyDidChange: (() -> Void)?

    public func updateHotkey(keyCode: UInt32, modifiers: UInt32) {
        self.hotkeyKeyCode = keyCode
        self.hotkeyModifiers = modifiers
        onHotkeyDidChange?()
    }

    public func updateCollapseHotkey(keyCode: UInt32, modifiers: UInt32) {
        self.collapseHotkeyKeyCode = keyCode
        self.collapseHotkeyModifiers = modifiers
        onCollapseHotkeyDidChange?()
    }

    @Published public var lastLiveNotePath: String {
        didSet { defaults.set(lastLiveNotePath, forKey: Keys.lastLiveNotePath) }
    }

    public init() {
        self.selectedVaultPath = defaults.string(forKey: Keys.selectedVaultPath) ?? ""
        self.hasConfirmedVault = defaults.bool(forKey: Keys.hasConfirmedVault)
        self.editorMode = EditorMode(rawValue: defaults.string(forKey: Keys.editorMode) ?? "") ?? .quickCapture
        self.captureTarget = CaptureTarget(rawValue: defaults.string(forKey: Keys.captureTarget) ?? "") ?? .dailyNote
        self.inboxRelativePath = defaults.string(forKey: Keys.inboxRelativePath) ?? "Inbox.md"
        self.dailyNoteHeading = defaults.string(forKey: Keys.dailyNoteHeading) ?? ""
        if defaults.object(forKey: Keys.prependTimestampOnCapture) != nil {
            self.prependTimestampOnCapture = defaults.bool(forKey: Keys.prependTimestampOnCapture)
        } else {
            self.prependTimestampOnCapture = true
        }
        self.timestampFormat = defaults.string(forKey: Keys.timestampFormat) ?? "HH:mm"
        self.attachmentFolderOverride = defaults.string(forKey: Keys.attachmentFolderOverride) ?? ""
        let savedOpacity = defaults.double(forKey: Keys.windowOpacity)
        self.windowOpacity = savedOpacity > 0.2 ? savedOpacity : 0.94
        if defaults.object(forKey: Keys.isPinned) != nil {
            self.isPinned = defaults.bool(forKey: Keys.isPinned)
        } else {
            self.isPinned = true
        }
        let savedFontSize = defaults.double(forKey: Keys.fontSize)
        self.fontSize = savedFontSize >= 11 ? savedFontSize : 14

        if defaults.object(forKey: Keys.hotkeyKeyCode) != nil {
            self.hotkeyKeyCode = UInt32(defaults.integer(forKey: Keys.hotkeyKeyCode))
        } else {
            self.hotkeyKeyCode = UInt32(kVK_Space)
        }
        if defaults.object(forKey: Keys.hotkeyModifiers) != nil {
            self.hotkeyModifiers = UInt32(defaults.integer(forKey: Keys.hotkeyModifiers))
        } else {
            self.hotkeyModifiers = UInt32(optionKey | shiftKey)
        }
        if defaults.object(forKey: Keys.collapseHotkeyKeyCode) != nil {
            self.collapseHotkeyKeyCode = UInt32(defaults.integer(forKey: Keys.collapseHotkeyKeyCode))
        } else {
            self.collapseHotkeyKeyCode = UInt32(kVK_ANSI_M)
        }
        if defaults.object(forKey: Keys.collapseHotkeyModifiers) != nil {
            self.collapseHotkeyModifiers = UInt32(defaults.integer(forKey: Keys.collapseHotkeyModifiers))
        } else {
            self.collapseHotkeyModifiers = UInt32(controlKey | optionKey)
        }
        self.lastLiveNotePath = defaults.string(forKey: Keys.lastLiveNotePath) ?? ""
    }

    public var savedWindowFrame: NSRect? {
        get {
            guard let str = defaults.string(forKey: Keys.lastWindowFrame) else { return nil }
            let rect = NSRectFromString(str)
            return rect.width >= 260 && rect.height >= 200 ? rect : nil
        }
        set {
            if let rect = newValue {
                defaults.set(NSStringFromRect(rect), forKey: Keys.lastWindowFrame)
            }
        }
    }

    public var collapsedOnRightEdge: Bool {
        get {
            if defaults.object(forKey: Keys.collapsedEdge) == nil { return true }
            return defaults.bool(forKey: Keys.collapsedEdge)
        }
        set { defaults.set(newValue, forKey: Keys.collapsedEdge) }
    }

    public var collapsedYFraction: Double {
        get {
            let val = defaults.double(forKey: Keys.collapsedYFraction)
            return val > 0 ? val : 0.72
        }
        set { defaults.set(newValue, forKey: Keys.collapsedYFraction) }
    }
}
