import AppKit
import ServiceManagement
import SwiftUI

@main
final class Curtshot: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var loginItem: NSMenuItem!
    private var settingsWindow: NSWindow?
    private var settings: Settings!

    static func main() {
        let app = NSApplication.shared
        let delegate = Curtshot()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = ShortcutStore(hotKeys: HotKeys())
        settings = Settings(store: store)
        store.onTrigger = { [weak self] binding in self?.trigger(binding) }

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(menuItem("Settings…", #selector(showSettings), key: ","))
        loginItem = menuItem("Launch at Login", #selector(toggleLogin))
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(menuItem("Quit Curtshot", #selector(quit), key: "q"))

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Curtshot")
        icon?.isTemplate = true
        statusItem.button?.image = icon
        statusItem.button?.toolTip = "Curtshot"
        statusItem.menu = menu
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let content = SettingsView(settings: settings, store: settings.store) { [weak self] in
                guard let self, let window = self.settingsWindow else { return }
                self.settings.chooseApp(in: window)
            }
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 525, height: 335),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "Curtshot Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: content)
            window.contentMinSize = NSSize(width: 465, height: 290)
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        settingsWindow?.deminiaturize(nil)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidResignKey(_ notification: Notification) {
        settings.cancelRecording()
    }

    private func trigger(_ binding: AppBinding) {
        if settings.recording != nil {
            settings.accept(binding.shortcut)
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: binding.app.bundleID) else {
            report("Couldn’t find \(binding.app.name). Is it still installed?")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.promptsUserIfNeeded = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] _, error in
            if let error {
                DispatchQueue.main.async { self?.report("Couldn’t open \(binding.app.name): \(error.localizedDescription)") }
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        let status = SMAppService.mainApp.status
        loginItem.state = status == .enabled ? .on : (status == .requiresApproval ? .mixed : .off)
        loginItem.title = status == .requiresApproval ? "Launch at Login (Approval Required)" : "Launch at Login"
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch { report("Couldn’t change Launch at Login: \(error.localizedDescription)") }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func menuItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func report(_ message: String) {
        showSettings()
        settings.message = message
    }
}
