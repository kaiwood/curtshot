import Combine
import Foundation

struct TargetApp: Codable {
    let bundleID: String
    let name: String
}

struct AppBinding: Codable, Identifiable {
    let id: UUID
    let app: TargetApp
    var shortcut: Shortcut
}

final class ShortcutStore: ObservableObject {
    @Published private(set) var bindings: [AppBinding] = []
    @Published private(set) var inactive: [UUID: String] = [:]
    private(set) var loadError: String?
    var onTrigger: ((AppBinding) -> Void)?
    var menuConflict: ((Shortcut) -> MenuBinding?)?

    private let hotKeys: HotKeyRegistering
    private let defaults: UserDefaults
    private let storageKey = "appBindings"
    private var tokens: [UUID: UInt32] = [:]

    init(hotKeys: HotKeyRegistering, defaults: UserDefaults = .standard) {
        self.hotKeys = hotKeys
        self.defaults = defaults
        guard let data = defaults.data(forKey: storageKey) else { return }
        do {
            bindings = try JSONDecoder().decode([AppBinding].self, from: data)
        } catch {
            loadError = "Saved shortcuts couldn’t be read. To avoid overwriting them, editing is disabled."
            return
        }
        for binding in bindings {
            do { tokens[binding.id] = try register(binding) }
            catch { inactive[binding.id] = error.localizedDescription }
        }
    }

    func add(_ app: TargetApp, shortcut: Shortcut) throws {
        try save(AppBinding(id: UUID(), app: app, shortcut: shortcut))
    }

    func change(_ id: UUID, to shortcut: Shortcut) throws {
        guard var binding = bindings.first(where: { $0.id == id }) else { return }
        if binding.shortcut.matches(shortcut), tokens[id] != nil { return }
        binding.shortcut = shortcut
        try save(binding)
    }

    func remove(_ id: UUID) throws {
        try checkEditable()
        let remaining = bindings.filter { $0.id != id }
        let data = try JSONEncoder().encode(remaining)
        if let token = tokens[id] { try hotKeys.unregister(token) }
        tokens[id] = nil
        inactive[id] = nil
        defaults.set(data, forKey: storageKey)
        bindings = remaining
    }

    private func save(_ binding: AppBinding) throws {
        try checkEditable()
        if let conflict = bindings.first(where: { $0.id != binding.id && $0.shortcut.matches(binding.shortcut) }) {
            throw BindingError(message: "\(binding.shortcut.label) is already assigned to \(conflict.app.name).")
        }
        if let conflict = menuConflict?(binding.shortcut) {
            throw BindingError(message: "\(binding.shortcut.label) is already assigned to \(conflict.command) in \(conflict.app.name).")
        }
        var updated = bindings
        if let index = updated.firstIndex(where: { $0.id == binding.id }) {
            updated[index] = binding
        } else {
            updated.append(binding)
        }
        let data = try JSONEncoder().encode(updated)
        let replacement = try register(binding)
        do {
            if let old = tokens[binding.id] { try hotKeys.unregister(old) }
        } catch {
            try? hotKeys.unregister(replacement)
            throw error
        }
        tokens[binding.id] = replacement
        inactive[binding.id] = nil
        defaults.set(data, forKey: storageKey)
        bindings = updated
    }

    private func register(_ binding: AppBinding) throws -> UInt32 {
        try hotKeys.register(binding.shortcut) { [weak self] in
            self?.onTrigger?(binding)
        }
    }

    private func checkEditable() throws {
        if let loadError { throw BindingError(message: loadError) }
    }
}

private struct BindingError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
