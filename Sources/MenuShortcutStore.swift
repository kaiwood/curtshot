import AppKit
import Combine

struct MenuInput: Codable {
    enum Kind: String, Codable { case key, mouse }

    let kind: Kind
    let code: UInt32
    let modifiers: UInt32
    let label: String

    init(kind: Kind, code: UInt32, modifiers: UInt32, label: String) {
        self.kind = kind
        self.code = code
        self.modifiers = modifiers
        self.label = label
    }

    init(_ event: NSEvent) {
        if event.type == .keyDown {
            let shortcut = Shortcut.keyboardShortcut(for: event)
            self.init(kind: .key, code: shortcut.keyCode, modifiers: shortcut.modifiers, label: shortcut.label)
        } else {
            let button = event.buttonNumber
            let name = ["Left Click", "Right Click", "Middle Click"]
            let label = name.indices.contains(button) ? name[button] : "Mouse Button \(button + 1)"
            let shortcut = Shortcut(keyCode: 0, modifiers: Shortcut.modifiers(for: event.modifierFlags), keyLabel: label)
            self.init(kind: .mouse, code: UInt32(button), modifiers: shortcut.modifiers, label: shortcut.label)
        }
    }

    var isSafeToRemap: Bool { kind != .mouse || code >= 2 || modifiers != 0 }

    func matches(kind: Kind, code: UInt32, modifiers: UInt32) -> Bool {
        self.kind == kind && self.code == code && self.modifiers == modifiers
    }

    func matches(_ shortcut: Shortcut) -> Bool {
        matches(kind: .key, code: shortcut.keyCode, modifiers: shortcut.modifiers)
    }
}

struct MenuBinding: Codable, Identifiable {
    let id: UUID
    let app: TargetApp
    let path: [String]
    let input: MenuInput

    var command: String { path.joined(separator: " › ") }
}

final class MenuShortcutStore: ObservableObject {
    @Published private(set) var bindings: [MenuBinding] = []
    @Published private(set) var warnings: [UUID: String] = [:]
    private(set) var loadError: String?

    private let defaults: UserDefaults
    private let global: ShortcutStore
    private let storageKey = "menuBindings"

    init(global: ShortcutStore, defaults: UserDefaults = .standard) {
        self.global = global
        self.defaults = defaults
        global.menuConflict = { [weak self] shortcut in self?.bindings.first { $0.input.matches(shortcut) } }
        guard let data = defaults.data(forKey: storageKey) else { return }
        do { bindings = try JSONDecoder().decode([MenuBinding].self, from: data) }
        catch { loadError = "Saved menu shortcuts couldn’t be read. To avoid overwriting them, editing is disabled." }
    }

    func binding(for bundleID: String, kind: MenuInput.Kind, code: UInt32, modifiers: UInt32) -> MenuBinding? {
        guard let binding = bindings.first(where: {
            $0.app.bundleID == bundleID && $0.input.matches(kind: kind, code: code, modifiers: modifiers)
        }), binding.input.isSafeToRemap, globalConflict(for: binding.input) == nil else { return nil }
        return binding
    }

    func save(_ binding: MenuBinding) throws {
        guard binding.input.isSafeToRemap else {
            throw MenuShortcutError(message: "Hold a modifier when assigning left or right click.")
        }
        if let conflict = globalConflict(for: binding.input) {
            throw MenuShortcutError(message: "\(binding.input.label) is already a global shortcut for \(conflict.app.name).")
        }
        if let conflict = self.binding(for: binding.app.bundleID, kind: binding.input.kind,
                                       code: binding.input.code, modifiers: binding.input.modifiers), conflict.id != binding.id {
            throw MenuShortcutError(message: "\(binding.input.label) is already assigned to \(conflict.command) in \(conflict.app.name).")
        }
        var updated = bindings
        if let index = updated.firstIndex(where: { $0.id == binding.id }) { updated[index] = binding }
        else { updated.append(binding) }
        try persist(updated)
        warnings[binding.id] = nil
    }

    func remove(_ id: UUID) throws {
        try persist(bindings.filter { $0.id != id })
        warnings[id] = nil
    }

    func report(_ message: String?, for id: UUID) {
        guard bindings.contains(where: { $0.id == id }), warnings[id] != message else { return }
        warnings[id] = message
    }

    private func globalConflict(for input: MenuInput) -> AppBinding? {
        global.bindings.first { input.matches($0.shortcut) }
    }

    private func persist(_ updated: [MenuBinding]) throws {
        if let loadError { throw MenuShortcutError(message: loadError) }
        defaults.set(try JSONEncoder().encode(updated), forKey: storageKey)
        bindings = updated
    }
}

struct MenuShortcutError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
