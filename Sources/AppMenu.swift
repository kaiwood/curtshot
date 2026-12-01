import AppKit
import ApplicationServices

// Titles are stored as individual components, not as one string: identical
// command names in different submenus must resolve to different elements.
enum AppMenu {
    static let queue = DispatchQueue(label: "Curtshot.AppMenu", qos: .userInitiated)

    static func commands(in pid: pid_t) throws -> [[String]] {
        let bar = try menuBar(in: pid)
        return commands(in: children(of: bar), prefix: [])
    }

    static func press(_ path: [String], in pid: pid_t, isStillFrontmost: () -> Bool) throws {
        var level = children(of: try menuBar(in: pid))
        var item: AXUIElement?
        for title in path {
            let matches = level.filter { attribute($0, kAXTitleAttribute) as? String == title }
            guard matches.count == 1, let match = matches.first else {
                throw MenuShortcutError(message: "Command not found or no longer unique. Choose it again in Settings.")
            }
            item = match
            level = submenu(of: match) ?? []
        }
        guard let item, submenu(of: item) == nil, canPress(item) else {
            throw MenuShortcutError(message: "This command is no longer available. Choose it again in Settings.")
        }
        guard attribute(item, kAXEnabledAttribute) as? Bool != false else {
            throw MenuShortcutError(message: "The command is currently disabled by the app.")
        }
        guard isStillFrontmost() else { return }
        guard AXUIElementPerformAction(item, kAXPressAction as CFString) == .success else {
            throw MenuShortcutError(message: "The app didn’t accept the menu command.")
        }
    }

    private static func menuBar(in pid: pid_t) throws -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let value = attribute(app, kAXMenuBarAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            throw MenuShortcutError(message: "Can’t read this app’s menu bar. Make sure the app is open and Curtshot has Accessibility access.")
        }
        return (value as! AXUIElement)
    }

    private static func commands(in level: [AXUIElement], prefix: [String]) -> [[String]] {
        guard prefix.count < 16 else { return [] }
        let named = level.compactMap { item -> (item: AXUIElement, title: String)? in
            guard let title = attribute(item, kAXTitleAttribute) as? String, !title.isEmpty else { return nil }
            return (item, title)
        }
        let counts = Dictionary(grouping: named, by: \.title)
        return named.flatMap { entry -> [[String]] in
            guard counts[entry.title]?.count == 1 else { return [] }
            let path = prefix + [entry.title]
            if let submenu = submenu(of: entry.item) { return commands(in: submenu, prefix: path) }
            return path.count > 1 && canPress(entry.item) ? [path] : []
        }
    }

    private static func submenu(of item: AXUIElement) -> [AXUIElement]? {
        let menus = children(of: item).filter { attribute($0, kAXRoleAttribute) as? String == kAXMenuRole }
        return menus.isEmpty ? nil : menus.flatMap(children(of:))
    }

    private static func canPress(_ item: AXUIElement) -> Bool {
        var actions: CFArray?
        return AXUIElementCopyActionNames(item, &actions) == .success
            && (actions as? [String])?.contains(kAXPressAction) == true
    }

    private static func children(of item: AXUIElement) -> [AXUIElement] {
        attribute(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func attribute(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success else { return nil }
        return value
    }
}
