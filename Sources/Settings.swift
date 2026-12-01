import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

final class Settings: ObservableObject {
    enum Recording {
        case add(TargetApp)
        case edit(UUID)
    }

    @Published private(set) var recording: Recording?
    @Published var message: String?
    @Published private(set) var reservedShortcut: Shortcut?
    let store: ShortcutStore
    private var keyMonitor: Any?

    init(store: ShortcutStore) { self.store = store }

    func chooseApp(in window: NSWindow) {
        cancelRecording()
        let panel = NSOpenPanel()
        panel.title = "Choose an App"
        panel.prompt = "Choose"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty else {
                self?.message = "That app doesn’t have a bundle identifier. Choose another app."
                return
            }
            let name = FileManager.default.displayName(atPath: url.path)
            self?.beginRecording(.add(TargetApp(bundleID: id, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name)))
        }
    }

    func beginRecording(_ target: Recording) {
        cancelRecording()
        message = nil
        recording = target
        // Listen only within this app, and only while the recorder is open.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.recording != nil else { return event }
            if event.isARepeat { return nil }
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == kVK_Escape && modifiers.isEmpty {
                self.cancelRecording()
            } else if let shortcut = Shortcut.record(event) {
                self.accept(shortcut)
            } else {
                self.reservedShortcut = nil
                self.message = "Use a key with Control, Option, or Command."
            }
            return nil
        }
    }

    func cancelRecording() {
        guard recording != nil else { return }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        recording = nil
        reservedShortcut = nil
        message = nil
    }

    func accept(_ shortcut: Shortcut) {
        guard let recording else { return }
        reservedShortcut = nil
        do {
            switch recording {
            case .add(let app): try store.add(app, shortcut: shortcut)
            case .edit(let id): try store.change(id, to: shortcut)
            }
            cancelRecording()
        } catch HotKeyError.reserved {
            reservedShortcut = shortcut
            message = "macOS reserves \(shortcut.label) and may still intercept it."
        } catch { message = error.localizedDescription }
    }

    func tryReservedShortcut() {
        guard var shortcut = reservedShortcut else { return }
        shortcut.tryWhenReserved = true
        accept(shortcut)
    }

    func remove(_ binding: AppBinding) {
        message = nil
        do { try store.remove(binding.id) }
        catch { message = error.localizedDescription }
    }

    var recordingName: String? {
        switch recording {
        case .add(let app): return app.name
        case .edit(let id): return store.bindings.first(where: { $0.id == id })?.app.name
        case nil: return nil
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var store: ShortcutStore
    let addApp: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Global Shortcuts").font(.title2.bold())
                Spacer()
                Button(action: addApp) { Label("Add App…", systemImage: "plus") }
                    .disabled(settings.recording != nil || store.loadError != nil)
            }
            Text("Launch or bring an app to the front from anywhere.")
                .foregroundStyle(.secondary)

            Group {
                if store.bindings.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "keyboard").font(.largeTitle).foregroundStyle(.secondary)
                        Text("No shortcuts yet").font(.headline)
                        Text("Choose Add App to set your first shortcut.").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(store.bindings) { binding in row(binding) }
                }
            }
            .frame(minHeight: 165)

            if let name = settings.recordingName {
                HStack {
                    Text("Press a shortcut for \(name)…").fontWeight(.medium)
                    Spacer()
                    if settings.reservedShortcut != nil {
                        Button("Try Anyway", action: settings.tryReservedShortcut)
                    }
                    Button("Cancel", action: settings.cancelRecording)
                }
            }
            if let message = store.loadError ?? settings.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(minWidth: 465, minHeight: 290)
    }

    private func row(_ binding: AppBinding) -> some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: binding.app.bundleID)
        let warning = store.inactive[binding.id] ?? (url == nil ? "App not found" : nil)
        return HStack(spacing: 10) {
            Group {
                if let url {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
                } else {
                    Image(systemName: "app.dashed").resizable().scaledToFit()
                }
            }
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)
            VStack(alignment: .leading) {
                Text(binding.app.name).lineLimit(1)
                if let warning { Text(warning).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Button(binding.shortcut.label) { settings.beginRecording(.edit(binding.id)) }
                .monospaced()
                .help("Change shortcut")
                .accessibilityLabel("Change shortcut for \(binding.app.name): \(binding.shortcut.label)")
            Button { settings.remove(binding) } label: { Image(systemName: "trash") }
                .help("Delete shortcut")
                .accessibilityLabel("Delete shortcut for \(binding.app.name)")
        }
        .padding(.vertical, 4)
        .disabled(settings.recording != nil)
    }
}
