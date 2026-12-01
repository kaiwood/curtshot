import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable {
    let keyCode: UInt32
    let modifiers: UInt32
    let keyLabel: String
    var tryWhenReserved: Bool?

    func matches(_ other: Self) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }

    var label: String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + keyLabel
    }

    static func modifiers(for flags: NSEvent.ModifierFlags) -> UInt32 {
        let mapping: [(NSEvent.ModifierFlags, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        return mapping.reduce(UInt32(0)) { $0 | (flags.contains($1.0) ? UInt32($1.1) : 0) }
    }

    static func record(_ event: NSEvent) -> Self? {
        guard !event.modifierFlags.intersection([.control, .option, .command]).isEmpty else { return nil }
        return keyboardShortcut(for: event)
    }

    static func keyboardShortcut(for event: NSEvent) -> Self {
        let modifiers = modifiers(for: event.modifierFlags)
        let keyCode = Int(event.keyCode)
        let special = [kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥",
                       kVK_Space: "Space", kVK_Escape: "⎋", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
                       kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
                       kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down"]
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        let label = special[keyCode] ?? functionKeys.firstIndex(of: keyCode).map { "F\($0 + 1)" }
            ?? event.characters(byApplyingModifiers: [])?.uppercased().nilIfEmpty ?? "Key \(keyCode)"
        return Self(keyCode: UInt32(keyCode), modifiers: modifiers, keyLabel: label)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

protocol HotKeyRegistering: AnyObject {
    func register(_ shortcut: Shortcut, action: @escaping () -> Void) throws -> UInt32
    func unregister(_ token: UInt32) throws
}

final class HotKeys: HotKeyRegistering {
    private static let signature: OSType = 0x43525354 // CRST
    private var handler: EventHandlerRef?
    private var entries: [UInt32: (ref: EventHotKeyRef, action: () -> Void)] = [:]
    private var pressed: Set<UInt32> = []
    private var nextToken: UInt32 = 0

    init() {
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            return Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue().handle(event)
        }, events.count, events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if status != noErr { handler = nil }
    }

    deinit {
        for entry in entries.values { UnregisterEventHotKey(entry.ref) }
        if let handler { RemoveEventHandler(handler) }
    }

    func register(_ shortcut: Shortcut, action: @escaping () -> Void) throws -> UInt32 {
        guard handler != nil else { throw HotKeyError.unavailable }
        guard shortcut.tryWhenReserved == true || !Self.isReserved(shortcut) else { throw HotKeyError.reserved }
        nextToken += 1
        let token = nextToken
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers,
                                         EventHotKeyID(signature: Self.signature, id: token),
                                         GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else { throw HotKeyError.registration(status) }
        entries[token] = (ref, action)
        return token
    }

    func unregister(_ token: UInt32) throws {
        guard let entry = entries[token] else { return }
        let status = UnregisterEventHotKey(entry.ref)
        guard status == noErr else { throw HotKeyError.removal(status) }
        entries.removeValue(forKey: token)
        pressed.remove(token)
    }

    private static func isReserved(_ shortcut: Shortcut) -> Bool {
        var result: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&result) == noErr,
              let systemKeys = result?.takeRetainedValue() as? [[String: Any]] else { return false }
        return systemKeys.contains {
            $0["kHISymbolicHotKeyEnabled"] as? Bool == true &&
            $0["kHISymbolicHotKeyCode"] as? UInt32 == shortcut.keyCode &&
            $0["kHISymbolicHotKeyModifiers"] as? UInt32 == shortcut.modifiers
        }
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var hotkey = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &hotkey)
        guard status == noErr, hotkey.signature == Self.signature, let entry = entries[hotkey.id] else {
            return OSStatus(eventNotHandledErr)
        }
        if GetEventKind(event) == kEventHotKeyPressed {
            pressed.insert(hotkey.id)
        } else if pressed.remove(hotkey.id) != nil {
            entry.action()
        }
        return noErr
    }
}

enum HotKeyError: LocalizedError {
    case unavailable, reserved, registration(OSStatus), removal(OSStatus)

    var errorDescription: String? {
        switch self {
        case .unavailable: return "The macOS hotkey service is unavailable."
        case .reserved: return "macOS reserves this shortcut and may still intercept it."
        case .registration(let status) where status == eventHotKeyExistsErr:
            return "This shortcut is already registered by another app."
        case .registration(let status):
            return "macOS couldn’t register this shortcut (\(status)). Try a different combination."
        case .removal(let status): return "macOS couldn’t release this shortcut (\(status))."
        }
    }
}
