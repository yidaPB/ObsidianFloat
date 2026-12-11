import Foundation
import Carbon
import AppKit

@MainActor
public final class GlobalHotkeyService {
    nonisolated(unsafe) private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?
    private var handlers: [UInt32: @MainActor () -> Void] = [:]

    private static let hotKeySignature: OSType = 0x4F42464C // 'OBFL'

    public init() {}

    deinit {
        for hk in hotKeyRefs.values {
            UnregisterEventHotKey(hk)
        }
        if let eh = eventHandlerRef {
            RemoveEventHandler(eh)
        }
    }

    @discardableResult
    public func register(
        id: UInt32 = 1,
        keyCode: UInt32,
        modifiers: UInt32,
        handler: @escaping @MainActor () -> Void
    ) -> OSStatus {
        unregister(id: id)
        handlers[id] = handler

        if eventHandlerRef == nil {
            var eventType = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )

            let userData = Unmanaged.passUnretained(self).toOpaque()
            let installStatus = InstallEventHandler(
                GetApplicationEventTarget(),
                { _, event, userData -> OSStatus in
                    guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                    var hotKeyID = EventHotKeyID()
                    let err = GetEventParameter(
                        event,
                        EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID),
                        nil,
                        MemoryLayout<EventHotKeyID>.size,
                        nil,
                        &hotKeyID
                    )
                    guard err == noErr, hotKeyID.signature == GlobalHotkeyService.hotKeySignature else {
                        return OSStatus(eventNotHandledErr)
                    }
                    let service = Unmanaged<GlobalHotkeyService>.fromOpaque(userData).takeUnretainedValue()
                    let matchedID = hotKeyID.id
                    Task { @MainActor in
                        service.handlers[matchedID]?()
                    }
                    return noErr
                },
                1,
                &eventType,
                userData,
                &eventHandlerRef
            )
            guard installStatus == noErr else { return installStatus }
        }

        var newRef: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: Self.hotKeySignature, id: id)
        let regStatus = RegisterEventHotKey(
            keyCode,
            modifiers,
            hkID,
            GetApplicationEventTarget(),
            0,
            &newRef
        )
        if regStatus == noErr, let newRef {
            hotKeyRefs[id] = newRef
        }
        return regStatus
    }

    public func unregister(id: UInt32) {
        if let hk = hotKeyRefs.removeValue(forKey: id) {
            UnregisterEventHotKey(hk)
        }
        handlers.removeValue(forKey: id)
    }

    public func unregister() {
        for hk in hotKeyRefs.values {
            UnregisterEventHotKey(hk)
        }
        hotKeyRefs.removeAll()
        handlers.removeAll()
        if let eh = eventHandlerRef {
            RemoveEventHandler(eh)
            eventHandlerRef = nil
        }
    }

    // MARK: - Formatting & Conversion

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        return carbon
    }

    public static func displayString(keyCode: UInt32, modifiers: UInt32) -> String {
        var parts: [String] = []
        if (modifiers & UInt32(controlKey)) != 0 { parts.append("⌃") }
        if (modifiers & UInt32(optionKey)) != 0 { parts.append("⌥") }
        if (modifiers & UInt32(shiftKey)) != 0 { parts.append("⇧") }
        if (modifiers & UInt32(cmdKey)) != 0 { parts.append("⌘") }
        parts.append(keyName(for: keyCode))
        return parts.joined()
    }

    public static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Escape: return "⎋"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Grave: return "`"
        default: return "#\(keyCode)"
        }
    }
}
