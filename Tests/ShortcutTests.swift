import AppKit
import Carbon.HIToolbox

private final class FakeHotKeys: HotKeyRegistering {
    enum Failure: Error { case taken }
    var blocked: UInt32?
    var reserved: UInt32?
    var entries: [UInt32: (shortcut: Shortcut, action: () -> Void)] = [:]
    private var next: UInt32 = 0

    func register(_ shortcut: Shortcut, action: @escaping () -> Void) throws -> UInt32 {
        if shortcut.keyCode == blocked || entries.values.contains(where: { $0.shortcut.matches(shortcut) }) {
            throw Failure.taken
        }
        if shortcut.keyCode == reserved && shortcut.tryWhenReserved != true { throw HotKeyError.reserved }
        next += 1
        entries[next] = (shortcut, action)
        return next
    }

    func unregister(_ token: UInt32) throws { entries[token] = nil }
}

@main
private enum ShortcutTests {
    static func main() throws {
        try CRUDAndConflicts()
        testRecording()
        try reservedShortcutOptIn()
        if CommandLine.arguments.contains("--native") { try nativeHotKeys() }
        print("Shortcut tests passed.")
    }

    private static func CRUDAndConflicts() throws {
        let suite = "local.curtshot.tests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let hotKeys = FakeHotKeys()
        let store = ShortcutStore(hotKeys: hotKeys, defaults: defaults)
        let app = TargetApp(bundleID: "example.test.app", name: "Test App")
        let first = Shortcut(keyCode: 1, modifiers: UInt32(cmdKey | controlKey), keyLabel: "S")
        let second = Shortcut(keyCode: 2, modifiers: first.modifiers, keyLabel: "D")
        expect(store.bindings.isEmpty, "The app starts without presets")
        try store.add(app, shortcut: first)
        let id = store.bindings[0].id
        var triggered: AppBinding?
        store.onTrigger = { triggered = $0 }
        hotKeys.entries.values.first?.action()
        expect(triggered?.app.bundleID == app.bundleID, "The binding dispatches the configured app")

        do {
            try store.add(app, shortcut: Shortcut(keyCode: first.keyCode, modifiers: first.modifiers, keyLabel: "Different"))
            fatalError("Duplicate shortcuts must be rejected even when their labels differ")
        } catch {
            expect(error.localizedDescription.contains(app.name), "Duplicate error identifies the conflicting app")
        }
        hotKeys.blocked = second.keyCode
        do {
            try store.change(id, to: second)
            fatalError("Editing to an unavailable shortcut must fail")
        } catch FakeHotKeys.Failure.taken {
            expect(store.bindings[0].shortcut.matches(first), "A failed edit leaves the row unchanged")
            expect(hotKeys.entries.values.first?.shortcut.matches(first) == true, "The old key remains registered")
        }

        hotKeys.blocked = nil
        try store.change(id, to: second)
        expect(hotKeys.entries.count == 1 && hotKeys.entries.values.first?.shortcut.matches(second) == true,
               "A successful edit releases the old key")
        let restoredKeys = FakeHotKeys()
        restoredKeys.blocked = second.keyCode
        let restored = ShortcutStore(hotKeys: restoredKeys, defaults: defaults)
        expect(restored.bindings.first?.id == id && restored.bindings.first?.shortcut.matches(second) == true,
               "Edited binding is restored across launches")
        expect(restored.inactive[id] != nil, "Conflicts at startup are reported without deleting the binding")
        restoredKeys.blocked = nil
        try restored.change(id, to: second)
        expect(restored.inactive[id] == nil && restoredKeys.entries.count == 1, "Recording the same key retries an inactive binding")
        try restored.remove(id)
        expect(restoredKeys.entries.isEmpty, "Removing a binding frees its key")
        expect(ShortcutStore(hotKeys: FakeHotKeys(), defaults: defaults).bindings.isEmpty, "Deletion persists")
    }

    private static func reservedShortcutOptIn() throws {
        _ = NSApplication.shared
        let suite = "local.curtshot.tests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let hotKeys = FakeHotKeys()
        let store = ShortcutStore(hotKeys: hotKeys, defaults: defaults)
        let settings = Settings(store: store)
        let app = TargetApp(bundleID: "example.test.app", name: "Test App")
        let original = Shortcut(keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(cmdKey | controlKey), keyLabel: "B")
        let reserved = Shortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: original.modifiers, keyLabel: "S")
        try store.add(app, shortcut: original)
        hotKeys.reserved = reserved.keyCode
        settings.beginRecording(.edit(store.bindings[0].id))
        settings.accept(reserved)
        expect(settings.reservedShortcut?.matches(reserved) == true, "A reserved shortcut offers explicit opt-in")
        expect(store.bindings[0].shortcut.matches(original), "The existing shortcut is kept until consent")
        hotKeys.blocked = reserved.keyCode
        settings.tryReservedShortcut()
        expect(store.bindings[0].shortcut.matches(original), "An override still respects registration failures")
        hotKeys.blocked = nil
        settings.accept(reserved)
        settings.tryReservedShortcut()
        expect(settings.recording == nil && store.bindings[0].shortcut.matches(reserved), "Opt-in saves the shortcut")
        let restoredKeys = FakeHotKeys()
        restoredKeys.reserved = reserved.keyCode
        let restored = ShortcutStore(hotKeys: restoredKeys, defaults: defaults)
        expect(restored.inactive.isEmpty && restoredKeys.entries.count == 1, "The per-shortcut opt-in survives a restart")
    }

    private static func testRecording() {
        func event(_ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                             windowNumber: 0, context: nil, characters: "b", charactersIgnoringModifiers: "b",
                             isARepeat: false, keyCode: UInt16(kVK_ANSI_B))!
        }
        expect(Shortcut.record(event([])) == nil, "Plain typing keys cannot become global shortcuts")
        let shortcut = Shortcut.record(event([.command, .control]))
        expect(shortcut?.modifiers == UInt32(cmdKey | controlKey), "Recorder maps modifiers to Carbon")
        expect(shortcut?.label == "⌃⌘B", "Recorder displays the captured key")
    }

    private static func nativeHotKeys() throws {
        _ = NSApplication.shared
        let hotKeys = HotKeys()
        let shortcut = Shortcut(keyCode: UInt32(kVK_F18), modifiers: UInt32(cmdKey | controlKey | optionKey), keyLabel: "F18")
        var calls = 0
        let token = try hotKeys.register(shortcut) { calls += 1 }
        do {
            _ = try hotKeys.register(shortcut) {}
            fatalError("macOS accepted a second exclusive registration")
        } catch {
            print("macOS rejected the duplicate exclusive registration.")
        }
        try sendHotKey(kEventHotKeyReleased, token: token)
        expect(calls == 0, "A release without a press does not trigger a freshly recorded hotkey")
        try sendHotKey(kEventHotKeyPressed, token: token)
        try sendHotKey(kEventHotKeyPressed, token: token)
        try sendHotKey(kEventHotKeyReleased, token: token)
        expect(calls == 1, "The native event handler fires once per press and release")
        try hotKeys.unregister(token)
        let reused = try hotKeys.register(shortcut) {}
        try hotKeys.unregister(reused)
        print("Native hotkey registration, dispatch, and release passed.")
    }

    private static func sendHotKey(_ kind: Int, token: UInt32) throws {
        var event: EventRef?
        let created = CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), GetCurrentEventTime(),
                                  EventAttributes(kEventAttributeNone), &event)
        expect(created == noErr && event != nil, "Create a native hotkey event")
        guard let event else { return }
        defer { ReleaseEvent(event) }
        var id = EventHotKeyID(signature: 0x43525354, id: token)
        let status = SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       MemoryLayout<EventHotKeyID>.size, &id)
        expect(status == noErr, "Set the hotkey event's ID")
        expect(SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr, "Deliver the hotkey event")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fatalError(message) }
    }
}
