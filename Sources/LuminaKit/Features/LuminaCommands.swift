import AppKit

@MainActor
enum LuminaCommands {
    static let all: [Command] = [
        Command(id: "clipboard-history", title: "Clipboard History", symbol: "doc.on.clipboard", color: .orange,
                keywords: ["paste", "copy", "pasteboard"], feature: .clipboard) { $0.push(ClipboardMode()) },
        Command(id: "emoji-picker", title: "Emoji Picker", symbol: "face.smiling", color: .yellow,
                keywords: ["emoji", "smiley", "symbols"], feature: .emoji) { $0.push(EmojiMode()) },
        Command(id: "scratchpad", title: "Scratchpad", symbol: "note.text", color: .yellow,
                keywords: ["notes", "note", "scratch", "sticky"], feature: .scratchpad) { launcher in
            launcher.hide()
            ScratchpadWindowController.shared.show()
        },
        Command(id: "search-files", title: "Search Files", symbol: "doc.text.magnifyingglass", color: .blue,
                keywords: ["find", "spotlight", "documents"], feature: .fileSearch) { $0.push(FileSearchMode()) },
        Command(id: "snippets", title: "Search Snippets", symbol: "text.quote", color: .purple,
                keywords: ["text expansion", "templates"], feature: .snippets) { $0.push(SnippetsMode()) },
        Command(id: "quit-apps", title: "Quit Applications", subtitle: "Running apps and memory use", symbol: "xmark.octagon.fill",
                color: .red, keywords: ["kill process", "force quit", "task manager", "activity"], feature: .quitApps) { $0.push(ProcessMode()) },
        Command(id: "my-schedule", title: "My Schedule", symbol: "calendar", color: .red,
                keywords: ["calendar", "events", "meetings", "agenda"], feature: .calendar) { $0.push(ScheduleMode()) },
        Command(id: "lumina-settings", title: "Lumina Settings", symbol: "gearshape.fill", color: .gray,
                keywords: ["preferences", "config", "hotkey"], accessory: "Lumina") { launcher in
            launcher.hide()
            SettingsWindowController.shared.show()
        },
        Command(id: "reload-apps", title: "Refresh App Index", symbol: "arrow.clockwise", keywords: ["rescan", "reload"], accessory: "Lumina") { launcher in
            AppIndex.shared.refreshIfNeeded(force: true)
            launcher.hide()
            HUD.shared.show("Refreshing applications")
        },
        Command(id: "scripts-folder", title: "Open Script Commands Folder", symbol: "folder.fill", keywords: ["scripts"], accessory: "Lumina", feature: .scripts) { launcher in
            launcher.hide()
            NSWorkspace.shared.open(Storage.scriptsDirectory)
        },
        Command(id: "create-script", title: "Create Script Command", symbol: "terminal.fill", color: .black, keywords: ["new script"], accessory: "Lumina", feature: .scripts) { launcher in
            launcher.hide()
            let url = Storage.scriptsDirectory.appendingPathComponent("hello-world-\(Int(Date().timeIntervalSince1970)).sh")
            try? ScriptCommand.template.write(to: url, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        },
        Command(id: "quit-lumina", title: "Quit Lumina", symbol: "power", keywords: ["exit"], accessory: "Lumina") { _ in
            NSApp.terminate(nil)
        },
    ]
}
