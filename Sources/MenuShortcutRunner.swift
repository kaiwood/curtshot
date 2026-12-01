import AppKit
import ApplicationServices
import Combine

final class MenuShortcutRunner: ObservableObject {
    enum Access { case ready, accessibility, inputMonitoring, unavailable }

    @Published private(set) var access: Access = .accessibility
    private let store: MenuShortcutStore
    private var subscription: AnyCancellable?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var activeKinds: Set<MenuInput.Kind> = []
    private var held: [Control: Invocation] = [:]

    private struct Control: Hashable {
        let kind: MenuInput.Kind
        let code: UInt32
    }

    private struct Invocation {
        let binding: MenuBinding
        let pid: pid_t

        var isFrontmost: Bool {
            let front = NSWorkspace.shared.frontmostApplication
            return front?.processIdentifier == pid && front?.bundleIdentifier == binding.app.bundleID
        }
    }

    init(store: MenuShortcutStore) {
        self.store = store
        subscription = store.$bindings.map { Set($0.map(\.input.kind)) }.removeDuplicates().sink { [weak self] kinds in
            self?.refresh(kinds: kinds)
        }
    }

    deinit { stop() }

    func refresh() { refresh(kinds: Set(store.bindings.map(\.input.kind))) }

    func requestAccess() {
        switch access {
        case .accessibility:
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        case .inputMonitoring: _ = CGRequestListenEventAccess()
        case .unavailable, .ready: break
        }
        refresh()
    }

    private func refresh(kinds: Set<MenuInput.Kind>) {
        guard AXIsProcessTrusted() else {
            stop()
            access = .accessibility
            return
        }
        let needsInputMonitoring = kinds.contains(.key) && !CGPreflightListenEventAccess()
        let usableKinds = needsInputMonitoring ? kinds.subtracting([.key]) : kinds
        let status: Access = needsInputMonitoring ? .inputMonitoring : .ready
        guard !usableKinds.isEmpty else {
            stop()
            access = status
            return
        }
        if usableKinds == activeKinds, let tap, CFMachPortIsValid(tap) {
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            access = status
            return
        }
        stop()
        var types: [CGEventType] = []
        if usableKinds.contains(.key) { types += [.keyDown, .keyUp] }
        if usableKinds.contains(.mouse) {
            types += [.leftMouseDown, .leftMouseUp, .leftMouseDragged,
                      .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                      .otherMouseDown, .otherMouseUp, .otherMouseDragged]
        }
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                         eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let runner = Unmanaged<MenuShortcutRunner>.fromOpaque(context).takeUnretainedValue()
            return runner.consume(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            access = CGPreflightListenEventAccess() ? .unavailable : .inputMonitoring
            return
        }
        self.tap = tap
        self.source = source
        activeKinds = usableKinds
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        access = status
    }

    private func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        activeKinds.removeAll()
        held.removeAll()
    }

    private func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            held.removeAll()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let control: Control
        switch type {
        case .keyDown, .keyUp:
            control = Control(kind: .key, code: UInt32(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)))
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged: control = Control(kind: .mouse, code: 0)
        case .rightMouseDown, .rightMouseUp, .rightMouseDragged: control = Control(kind: .mouse, code: 1)
        case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            control = Control(kind: .mouse, code: UInt32(truncatingIfNeeded: event.getIntegerValueField(.mouseEventButtonNumber)))
        default: return false
        }
        switch type {
        case .keyUp, .leftMouseUp, .rightMouseUp, .otherMouseUp:
            guard let invocation = held.removeValue(forKey: control) else { return false }
            if invocation.isFrontmost { invoke(invocation) }
            return true
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return held[control] != nil
        default:
            if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
                return held[control] != nil
            }
            if held[control] != nil { held[control] = nil }
            let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
            guard let front = NSWorkspace.shared.frontmostApplication,
                  front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let bundleID = front.bundleIdentifier,
                  let binding = store.binding(for: bundleID, kind: control.kind, code: control.code,
                                              modifiers: Shortcut.modifiers(for: flags)) else { return false }
            held[control] = Invocation(binding: binding, pid: front.processIdentifier)
            return true
        }
    }

    private func invoke(_ invocation: Invocation) {
        AppMenu.queue.async { [weak self] in
            guard invocation.isFrontmost else { return }
            let message: String?
            do {
                try AppMenu.press(invocation.binding.path, in: invocation.pid, isStillFrontmost: { invocation.isFrontmost })
                message = nil
            } catch { message = error.localizedDescription }
            DispatchQueue.main.async { [weak self] in self?.store.report(message, for: invocation.binding.id) }
        }
    }
}
