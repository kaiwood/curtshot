import AppKit
import SwiftUI

final class MenuShortcutSettings: ObservableObject {
    struct RunningApp: Identifiable {
        let id: pid_t
        let target: TargetApp
    }

    @Published var isEditing = false
    @Published private(set) var apps: [RunningApp] = []
    @Published private(set) var selectedApp: pid_t?
    @Published private(set) var commands: [[String]] = []
    @Published var path: [String]?
    @Published private(set) var input: MenuInput?
    @Published private(set) var loading = false
    @Published private(set) var menuMessage: String?
    @Published private(set) var message: String?
    @Published private(set) var recording = false

    let store: MenuShortcutStore
    private var original: MenuBinding?
    private var request = UUID()
    private var monitor: Any?

    init(store: MenuShortcutStore) { self.store = store }

    func edit(_ binding: MenuBinding? = nil) {
        original = binding
        input = binding?.input
        message = nil
        updateApps()
        selectedApp = apps.first { $0.target.bundleID == binding?.app.bundleID }?.id
        path = binding?.path
        loadCommands()
        isEditing = true
    }

    func close() {
        stopRecording()
        isEditing = false
        request = UUID()
    }

    func refresh() {
        let currentID = target?.bundleID
        updateApps()
        let refreshed = apps.first { $0.target.bundleID == currentID }?.id
        selectedApp = refreshed
        if currentID != target?.bundleID { path = nil }
        loadCommands()
    }

    private func updateApps() {
        apps = NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let bundleID = app.bundleIdentifier, let name = app.localizedName else { return nil }
            return RunningApp(id: app.processIdentifier, target: TargetApp(bundleID: bundleID, name: name))
        }.sorted { $0.target.name.localizedStandardCompare($1.target.name) == .orderedAscending }
    }

    func selectApp(_ pid: pid_t?) {
        guard selectedApp != pid else { return }
        selectedApp = pid
        path = nil
        loadCommands()
    }

    private func loadCommands() {
        let request = UUID()
        self.request = request
        commands = []
        menuMessage = nil
        loading = false
        guard let pid = selectedApp else { return }
        loading = true
        AppMenu.queue.async { [weak self] in
            let result = Result { try AppMenu.commands(in: pid) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.request == request else { return }
                self.loading = false
                switch result {
                case .success(let paths):
                    self.commands = paths
                    if paths.isEmpty { self.menuMessage = "No assignable menu commands were found." }
                case .failure(let error): self.menuMessage = error.localizedDescription
                }
            }
        }
    }

    var target: TargetApp? { apps.first { $0.id == selectedApp }?.target ?? original?.app }
    var appPlaceholder: String {
        if selectedApp == nil, let original { return original.app.name }
        return "Choose an app"
    }
    var canSave: Bool { target != nil && path != nil && input != nil && !recording }

    func save() {
        guard let target, let path, let input else { return }
        do {
            try store.save(MenuBinding(id: original?.id ?? UUID(), app: target, path: path, input: input))
            close()
        } catch { message = error.localizedDescription }
    }

    func beginRecording() {
        guard !recording else { return }
        message = nil
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .otherMouseDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.recording, NSApp.isActive else { return event }
            switch event.type {
            case .keyDown: if event.isARepeat { return nil }
            case .leftMouseDown, .rightMouseDown:
                // Leave ordinary clicks alone so Cancel and the window controls remain usable.
                guard Shortcut.modifiers(for: event.modifierFlags) != 0 else { return event }
            default: break
            }
            self.input = MenuInput(event)
            self.stopRecording()
            return nil
        }
    }

    func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }

    func captureGlobal(_ shortcut: Shortcut) -> Bool {
        guard recording else { return false }
        input = MenuInput(kind: .key, code: shortcut.keyCode, modifiers: shortcut.modifiers, label: shortcut.label)
        stopRecording()
        return true
    }
}

struct MenuShortcutView: View {
    @ObservedObject var settings: MenuShortcutSettings
    @ObservedObject var store: MenuShortcutStore
    @ObservedObject var runner: MenuShortcutRunner

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Menu Shortcuts").font(.title2.bold())
                Spacer()
                Button { settings.edit() } label: { Label("Add Shortcut…", systemImage: "plus") }
                    .disabled(runner.access == .accessibility || store.loadError != nil)
            }
            Text("Run an app’s menu commands with a key or mouse button while that app is frontmost.")
                .foregroundStyle(.secondary)
            permissionNotice
            if store.bindings.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "menubar.rectangle").font(.largeTitle).foregroundStyle(.secondary)
                    Text("No menu shortcuts yet").font(.headline)
                    Text("Open the app you want to configure, then choose Add Shortcut.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(store.bindings) { binding in row(binding) }
            }
            if let error = store.loadError { Label(error, systemImage: "exclamationmark.triangle").font(.callout) }
        }
        .padding(20)
        .sheet(isPresented: $settings.isEditing, onDismiss: settings.close) {
            MenuShortcutEditor(settings: settings)
        }
        .onAppear(perform: runner.refresh)
    }

    @ViewBuilder private var permissionNotice: some View {
        if runner.access != .ready {
            HStack {
                switch runner.access {
                case .accessibility:
                    Label("Allow Curtshot in System Settings → Privacy & Security → Accessibility to read and run menu commands.", systemImage: "lock.shield")
                    Button("Request Access", action: runner.requestAccess)
                case .inputMonitoring:
                    Label("Allow Input Monitoring if prompted, then quit and reopen Curtshot if needed.", systemImage: "lock.shield")
                    Button("Request Access", action: runner.requestAccess)
                case .unavailable:
                    Label("macOS couldn’t enable menu shortcuts. Try reopening Curtshot.", systemImage: "exclamationmark.triangle")
                case .ready: EmptyView()
                }
                Button("Check Again", action: runner.refresh)
            }
            .font(.callout)
        }
    }

    private func row(_ binding: MenuBinding) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(binding.command).lineLimit(1).help(binding.command)
                Text(binding.app.name).foregroundStyle(.secondary).font(.caption)
                if let warning = store.warnings[binding.id] {
                    Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary).font(.caption)
                }
            }
            Spacer()
            Button(binding.input.label) { settings.edit(binding) }
                .monospaced()
                .help("Edit shortcut")
                .accessibilityLabel("Edit \(binding.app.name): \(binding.command), \(binding.input.label)")
            Button { try? store.remove(binding.id) } label: { Image(systemName: "trash") }
                .help("Delete shortcut")
                .accessibilityLabel("Delete \(binding.app.name) shortcut for \(binding.command)")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
    }
}

private struct MenuShortcutEditor: View {
    @ObservedObject var settings: MenuShortcutSettings
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Assign a Menu Shortcut").font(.headline)
            HStack {
                Picker("Running App", selection: Binding(get: { settings.selectedApp }, set: settings.selectApp)) {
                    Text(settings.appPlaceholder).tag(nil as pid_t?)
                    ForEach(settings.apps) { app in Text(app.target.name).tag(Optional(app.id)) }
                }
                Button("Refresh", action: settings.refresh)
            }
            TextField("Filter menu commands", text: $search)
            List(selection: $settings.path) {
                ForEach(settings.commands.filter(matchesSearch), id: \.self) { path in
                    Text(path.joined(separator: " › ")).tag(path)
                }
            }
            .overlay {
                if settings.loading { ProgressView("Reading menus…") }
                else if let message = settings.menuMessage { Text(message).foregroundStyle(.secondary).padding() }
                else if settings.selectedApp == nil { Text("Open the app, then click Refresh to read its menus.").foregroundStyle(.secondary).padding() }
            }
            if let path = settings.path { Text(path.joined(separator: " › ")).font(.callout).lineLimit(2) }
            HStack {
                if settings.recording {
                    Text("Press a key or mouse button…").fontWeight(.medium)
                    Button("Stop Recording", action: settings.stopRecording)
                } else {
                    Button(settings.input?.label ?? "Record Input…", action: settings.beginRecording)
                        .help("Record a key or mouse button")
                    Text("Left and right click require a modifier.").foregroundStyle(.secondary)
                }
            }
            if let message = settings.message {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", action: settings.close)
                Button("Save Shortcut", action: settings.save)
                    .disabled(!settings.canSave)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 420)
        .onChange(of: settings.selectedApp) { _ in search = "" }
    }

    private func matchesSearch(_ path: [String]) -> Bool {
        search.isEmpty || path.joined(separator: " ").localizedCaseInsensitiveContains(search)
    }
}
