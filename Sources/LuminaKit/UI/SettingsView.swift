import AppKit
import SwiftUI

enum SettingsTab: Hashable {
    case general, apps, features, extensions, focus, hotkeys, quicklinks, snippets, about
}

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    private let selection = SettingsSelection()

    func show(tab: SettingsTab? = nil) {
        if let tab { selection.tab = tab }
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(selection: selection)))
            window.title = "Lumina Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.setContentSize(NSSize(width: 760, height: 580))
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

final class SettingsSelection: ObservableObject {
    @Published var tab: SettingsTab = .general
}

struct SettingsView: View {
    @ObservedObject var selection: SettingsSelection
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        TabView(selection: $selection.tab) {
            GeneralSettings(settings: settings)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            AppSettings(settings: settings)
                .tabItem { Label("Apps", systemImage: "app.badge") }
                .tag(SettingsTab.apps)
            FeatureSettings(settings: settings)
                .tabItem { Label("Features", systemImage: "square.grid.2x2") }
                .tag(SettingsTab.features)
            ExtensionSettings(settings: settings)
                .tabItem { Label("Extensions", systemImage: "puzzlepiece.extension") }
                .tag(SettingsTab.extensions)
            FocusSettings(settings: settings)
                .tabItem { Label("Focus", systemImage: "target") }
                .tag(SettingsTab.focus)
            HotkeySettings(settings: settings)
                .tabItem { Label("Hotkeys", systemImage: "keyboard") }
                .tag(SettingsTab.hotkeys)
            QuicklinkSettings(settings: settings)
                .tabItem { Label("Quicklinks", systemImage: "link") }
                .tag(SettingsTab.quicklinks)
            SnippetSettings(settings: settings)
                .tabItem { Label("Snippets", systemImage: "text.quote") }
                .tag(SettingsTab.snippets)
            AboutSettings(settings: settings)
                .tabItem { Label("About", systemImage: "info.circle") }
                .tag(SettingsTab.about)
        }
        .frame(width: 760, height: 580)
    }
}

private struct GeneralSettings: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section("Launcher") {
                LabeledContent("Open Lumina") {
                    HotkeyRecorder(hotkey: Binding(
                        get: { settings.data.launcherHotkey },
                        set: { settings.data.launcherHotkey = $0 ?? .defaultLauncher }
                    ), allowsClearing: false)
                }
                Toggle("Launch at login", isOn: Binding(get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
                Toggle("Show menu bar icon", isOn: $settings.data.showMenuBarIcon)
            }
            Section("Search") {
                Picker("Default web search", selection: $settings.data.defaultSearchKeyword) {
                    ForEach(settings.data.quicklinks.filter(\.needsQuery)) { link in
                        Text(link.name).tag(link.keyword)
                    }
                }
                Stepper("Keep \(settings.data.clipboardHistoryLimit) clipboard items", value: $settings.data.clipboardHistoryLimit, in: 20...2000, step: 20)
            }
            Section("Permissions") {
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    PermissionRow(title: "Accessibility", detail: "Window management and pasting into apps",
                                  granted: Accessibility.isTrusted) {
                        Accessibility.requestIfNeeded()
                        Accessibility.openSettings()
                    }
                }
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    PermissionRow(title: "macOS Calendar", detail: "Optional when using Google Calendar",
                                  granted: CalendarService.shared.isAuthorized) {
                        Task { _ = await CalendarService.shared.requestAccess() }
                    }
                }
            }
            Section("Data") {
                HStack {
                    Button("Open Data Folder") { NSWorkspace.shared.open(Storage.directory) }
                    Button("Open Scripts Folder") { NSWorkspace.shared.open(Storage.scriptsDirectory) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let request: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Grant…", action: request)
            }
        }
    }
}

private struct HotkeySettings: View {
    @ObservedObject var settings: Settings
    @State private var filter = ""

    private var commands: [Command] {
        CommandRegistry.enabled.filter { filter.isEmpty || FuzzyMatcher.score(filter, in: $0.title) != nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Filter commands", text: $filter)
                .textFieldStyle(.roundedBorder)
                .padding(12)
            List(commands, id: \.id) { command in
                HStack {
                    IconView(icon: .symbol(command.symbol, command.color), size: 22)
                    Text(command.title)
                    Text(command.accessory).foregroundStyle(.secondary).font(.caption)
                    Spacer()
                    HotkeyRecorder(hotkey: Binding(
                        get: { settings.data.commandHotkeys[command.id] },
                        set: { settings.data.commandHotkeys[command.id] = $0 }
                    ))
                }
                .padding(.vertical, 2)
            }
        }
    }
}

private struct QuicklinkSettings: View {
    @ObservedObject var settings: Settings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Type a keyword and a query in Lumina, e.g. “gh swiftui”. Use {query} in the URL where the search text goes.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding([.horizontal, .top], 12)
            List {
                HStack {
                    Text("Name").frame(width: 130, alignment: .leading)
                    Text("Keyword").frame(width: 70, alignment: .leading)
                    Text("URL")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                ForEach($settings.data.quicklinks) { $link in
                    HStack {
                        TextField("Name", text: $link.name).frame(width: 130)
                        TextField("kw", text: $link.keyword).frame(width: 70)
                        TextField("https://example.com/search?q={query}", text: $link.url)
                        Button {
                            settings.data.quicklinks.removeAll { $0.id == link.id }
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                    }
                    .textFieldStyle(.roundedBorder)
                }
            }
            HStack {
                Button("Add Quicklink") {
                    settings.data.quicklinks.append(Quicklink(name: "New Quicklink", keyword: "", url: "https://"))
                }
                Spacer()
                Button("Restore Defaults") { settings.data.quicklinks = Quicklink.defaults }
            }
            .padding(12)
        }
    }
}

private struct SnippetSettings: View {
    @ObservedObject var settings: Settings
    @State private var selectedID: UUID?

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selectedID) {
                    ForEach(settings.data.snippets) { snippet in
                        VStack(alignment: .leading) {
                            Text(snippet.name.isEmpty ? "Untitled" : snippet.name)
                            if !snippet.keyword.isEmpty {
                                Text(snippet.keyword).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .tag(snippet.id)
                    }
                }
                HStack {
                    Button {
                        let snippet = Snippet(name: "New Snippet", keyword: "", text: "")
                        settings.data.snippets.append(snippet)
                        selectedID = snippet.id
                    } label: { Image(systemName: "plus") }
                    Button {
                        settings.data.snippets.removeAll { $0.id == selectedID }
                        selectedID = nil
                    } label: { Image(systemName: "minus") }
                    .disabled(selectedID == nil)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
            .frame(width: 200)
            Divider()
            if let index = settings.data.snippets.firstIndex(where: { $0.id == selectedID }) {
                Form {
                    TextField("Name", text: $settings.data.snippets[index].name)
                    TextField("Keyword", text: $settings.data.snippets[index].keyword)
                    Section("Text") {
                        TextEditor(text: $settings.data.snippets[index].text)
                            .font(.system(size: 13, design: .monospaced))
                            .frame(minHeight: 200)
                    }
                    Text("Placeholders: {date} {time} {datetime} {clipboard} {uuid}")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .formStyle(.grouped)
            } else {
                Text("Select or add a snippet")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct AboutSettings: View {
    @ObservedObject var settings: Settings

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("Lumina").font(.largeTitle.bold())
            Text("Created by Kelly C").foregroundStyle(.secondary)
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                tip(settings.data.launcherHotkey.display, "Open Lumina")
                tip("↑ ↓  ⌃N ⌃P", "Move selection")
                tip("↵", "Run primary action")
                tip("⌘↵", "Run secondary action")
                tip("⌘K", "Show all actions")
                tip("⌘1–9", "Run result by position")
                tip("esc", "Clear, go back, close")
                tip(":heart", "Emoji inline")
                tip("gh swift", "Quicklink search")
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tip(_ key: String, _ text: String) -> some View {
        HStack {
            Text(key).font(.system(.body, design: .monospaced)).frame(width: 120, alignment: .trailing)
            Text(text).foregroundStyle(.secondary)
        }
    }
}

struct HotkeyRecorder: View {
    @Binding var hotkey: Hotkey?
    var allowsClearing = true
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Button(action: { recording ? stop() : start() }) {
                Text(recording ? "Type shortcut…" : (hotkey?.display ?? "Record Shortcut"))
                    .frame(minWidth: 110)
                    .foregroundStyle(hotkey == nil && !recording ? .secondary : .primary)
            }
            if allowsClearing, hotkey != nil, !recording {
                Button { hotkey = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.borderless)
            }
        }
        .onDisappear { if recording { stop() } }
    }

    private func start() {
        recording = true
        HotKeyCenter.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                if event.keyCode == 53 {
                    stop()
                    return nil
                }
                let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
                guard !modifiers.isEmpty || Hotkey.isFunctionKey(event.keyCode) else {
                    NSSound.beep()
                    return nil
                }
                hotkey = Hotkey(event: event)
                stop()
                return nil
            }
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        HotKeyCenter.shared.reload()
    }
}
