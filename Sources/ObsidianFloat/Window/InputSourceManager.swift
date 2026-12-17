import Carbon
import Foundation

public struct InputSourceSnapshot: Equatable, Sendable {
    public let id: String
    /// `true` for CJK / IME input modes (e.g. Simplified Chinese Pinyin `com.apple.inputmethod.SCIM.ITABC`,
    /// Sogou, WeType, Rime), `false` for pure keyboard layouts (e.g. `com.apple.keylayout.ABC`).
    public let isInputMethodMode: Bool
}

@MainActor
public enum InputSourceManager {
    public static func current() -> InputSourceSnapshot? {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return nil
        }
        guard let idPtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else {
            return nil
        }
        let id = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
        var isIME = false
        if let typePtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceType) {
            let typeStr = Unmanaged<CFString>.fromOpaque(typePtr).takeUnretainedValue() as String
            isIME = (typeStr != (kTISTypeKeyboardLayout as String))
        } else if id.localizedCaseInsensitiveContains("inputmethod") {
            isIME = true
        }
        return InputSourceSnapshot(id: id, isInputMethodMode: isIME)
    }

    @discardableResult
    public static func select(id: String) -> Bool {
        guard !id.isEmpty else { return false }
        if current()?.id == id {
            return true
        }
        let filter: [String: Any] = [
            kTISPropertyInputSourceID as String: id,
            kTISPropertyInputSourceIsSelectCapable as String: kCFBooleanTrue as Any
        ]
        guard let listRef = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue(),
              let sources = listRef as? [TISInputSource],
              let target = sources.first else {
            return false
        }
        return TISSelectInputSource(target) == noErr
    }
}
