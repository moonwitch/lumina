import AppKit

/// Shell scripts in ~/Library/Application Support/Lumina/Scripts, using Raycast-style metadata comments:
///
///     # @lumina.title Say Hello        (or @raycast.title)
///     # @lumina.icon 👋
///     # @lumina.mode compact           (silent | compact | fullOutput)
///     # @lumina.argument1 { "placeholder": "Name" }
struct ScriptCommand {
    enum OutputMode: String { case silent, compact, fullOutput }

    let path: String
    let title: String
    let icon: String?
    let mode: OutputMode
    let argumentPlaceholder: String?
    private let hasShebang: Bool

    init?(path: String) {
        guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        var meta: [String: String] = [:]
        for line in contents.components(separatedBy: .newlines).prefix(40) {
            guard let groups = line.firstMatch(#"^\s*(?:#|//|--)\s*@(?:lumina|raycast)\.(\w+)\s+(.+)$"#),
                  let key = groups[1], let value = groups[2] else { continue }
            meta[key] = value.trimmingCharacters(in: .whitespaces)
        }
        guard let title = meta["title"] else { return nil }
        self.path = path
        self.title = title
        hasShebang = contents.hasPrefix("#!")
        icon = meta["icon"]
        mode = meta["mode"].flatMap(OutputMode.init(rawValue:)) ?? .compact
        argumentPlaceholder = meta["argument1"].map { raw in
            raw.firstMatch(#""placeholder"\s*:\s*"([^"]*)""#)?[1].flatMap { $0 } ?? "Argument"
        }
    }

    @MainActor
    static func all() -> [ScriptCommand] {
        let directory = Storage.scriptsDirectory
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.sorted().compactMap { ScriptCommand(path: directory.appendingPathComponent($0).path) }
    }

    @MainActor
    func run(argument: String?, launcher: Launcher) {
        launcher.hide()
        let executable = hasShebang && FileManager.default.isExecutableFile(atPath: path)
        let arguments = argument.map { [$0] } ?? []
        let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
        Task {
            let result = executable
                ? await Shell.runAsync(path, arguments, currentDirectory: directory)
                : await Shell.runAsync("/bin/zsh", [path] + arguments, currentDirectory: directory)
            let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            switch mode {
            case .fullOutput:
                launcher.push(TextOutputMode(title: title, text: output))
            case .compact:
                let last = output.components(separatedBy: .newlines).last ?? ""
                HUD.shared.show(last.isEmpty ? "\(title) finished" : last,
                                symbol: result.status == 0 ? "checkmark.circle.fill" : "xmark.octagon.fill")
            case .silent:
                if result.status != 0 { HUD.shared.show("\(title) failed", symbol: "xmark.octagon.fill") }
            }
        }
    }

    static let template = """
    #!/bin/zsh

    # @lumina.title Hello World
    # @lumina.icon 👋
    # @lumina.mode compact
    # @lumina.argument1 { "placeholder": "Name" }

    echo "Hello, ${1:-world}!"

    """
}

@MainActor
final class ScriptsProvider: ResultProvider {
    func search(_ query: String) async -> [ResultItem] {
        guard Feature.scripts.isOn else { return [] }
        return ScriptCommand.all().compactMap { item(for: $0).matching(query, weight: 0.95) }
    }

    func suggestionCandidates() -> [ResultItem] {
        Feature.scripts.isOn ? ScriptCommand.all().map(item(for:)) : []
    }

    private func item(for script: ScriptCommand) -> ResultItem {
        let run: ItemAction
        if let placeholder = script.argumentPlaceholder {
            run = .push("Run Script", symbol: "play.fill") {
                ArgumentMode(title: script.title, placeholder: placeholder, symbol: "terminal", actionTitle: "Run with") { argument, launcher in
                    script.run(argument: argument, launcher: launcher)
                }
            }
        } else {
            run = ItemAction(title: "Run Script", symbol: "play.fill") { script.run(argument: nil, launcher: $0) }
        }
        return ResultItem(
            id: "script:" + script.path, title: script.title, subtitle: (script.path as NSString).lastPathComponent,
            icon: script.icon.map(ItemIcon.emoji) ?? .symbol("terminal", .black), accessory: "Script",
            actions: [
                run,
                .open(URL(fileURLWithPath: script.path), title: "Edit Script"),
                .revealInFinder(script.path),
            ]
        )
    }
}
