import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A shell command running in a login zsh, with output streamed into the launcher.
@MainActor
final class ShellSession: ObservableObject {
    let command: String
    @Published private(set) var output = ""
    @Published private(set) var isRunning = false
    @Published private(set) var exitCode: Int32?
    private var process: Process?

    private static let ansi = try! NSRegularExpression(pattern: "\u{1B}(\\[[0-9;?]*[ -/]*[@-~]|\\][^\u{07}]*\u{07}|[()][A-Z0-9])")
    private static let maxOutput = 300_000

    init(command: String) {
        self.command = command
    }

    func start() {
        guard !isRunning else { return }
        output = ""
        exitCode = nil
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", command]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var env = Shell.environment
        env["TERM"] = "dumb"
        env["NO_COLOR"] = "1"
        env["CLICOLOR"] = "0"
        env["HOMEBREW_NO_COLOR"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["NONINTERACTIVE"] = "1"
        process.environment = env
        // No stdin: anything that prompts fails fast instead of hanging.
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.append(text) } }
        }
        process.terminationHandler = { [weak self] process in
            let status = process.terminationStatus
            // Let the last output chunks land before marking the run finished.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { MainActor.assumeIsolated { self?.finish(status) } }
        }
        do {
            try process.run()
            self.process = process
            isRunning = true
        } catch {
            output = error.localizedDescription
            exitCode = -1
        }
    }

    func stop() {
        guard let process, process.isRunning else { return }
        process.interrupt()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak process] in
            if process?.isRunning == true { process?.terminate() }
        }
    }

    private func append(_ text: String) {
        var cleaned = Self.ansi.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        cleaned = cleaned.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        output += cleaned
        if output.utf8.count > Self.maxOutput {
            output = "…\n" + String(output.suffix(Self.maxOutput * 2 / 3))
        }
    }

    private func finish(_ status: Int32) {
        isRunning = false
        exitCode = status
        process = nil
        let launcher = Launcher.shared
        let onScreen = launcher.isVisible && (launcher.mode as? TerminalMode)?.session === self
        if !onScreen {
            HUD.shared.show(status == 0 ? "Finished: \(command)" : "Failed (\(status)): \(command)",
                            symbol: status == 0 ? "checkmark.circle.fill" : "xmark.octagon.fill")
        }
    }
}

@MainActor
enum Terminal {
    private static let historyFile = "terminal-history.json"
    private(set) static var history: [String] = Storage.load([String].self, from: historyFile) ?? []

    static func run(_ command: String, launcher: Launcher) {
        record(command)
        let session = ShellSession(command: command)
        session.start()
        launcher.push(TerminalMode(session: session))
    }

    /// Opens the command in Ghostty if installed, otherwise Terminal, for commands that need input.
    static func openInTerminalApp(_ command: String) {
        record(command)
        let ghostty = "/Applications/Ghostty.app"
        if FileManager.default.fileExists(atPath: ghostty) {
            Shell.launch("/usr/bin/open", ["-na", ghostty, "--args", "-e", "/bin/zsh", "-lc", command + "; exec /bin/zsh -l"])
        } else {
            let quoted = "'" + command.replacingOccurrences(of: "'", with: "'\\''") + "'"
            let invocation = "/bin/zsh -lc " + quoted
            let escaped = invocation.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            Shell.appleScript("tell application \"Terminal\"\nactivate\ndo script \"\(escaped)\"\nend tell")
        }
    }

    private static func record(_ command: String) {
        history.removeAll { $0 == command }
        history.insert(command, at: 0)
        history = Array(history.prefix(100))
        Storage.save(history, to: historyFile)
    }

    static func item(_ command: String, title: String? = nil, score: Double, section: String? = nil) -> ResultItem {
        ResultItem(
            id: "shell:" + command, title: title ?? command, subtitle: title == nil ? nil : command,
            icon: .symbol("terminal.fill", .black), accessory: "Shell", section: section, score: score, recordsUsage: false,
            actions: [
                ItemAction(title: "Run in Lumina", symbol: "play.fill") { run(command, launcher: $0) },
                ItemAction(title: "Run in Terminal App", symbol: "macwindow") { launcher in
                    launcher.hide()
                    openInTerminalApp(command)
                },
                .copy(command, title: "Copy Command"),
            ]
        )
    }

    /// Items for the typed command plus matching history.
    static func items(for command: String, score: Double) -> [ResultItem] {
        var items: [ResultItem] = []
        if !command.isEmpty { items.append(item(command, title: "Run “\(command)”", score: score)) }
        let matches = history.filter { $0 != command && (command.isEmpty || $0.localizedCaseInsensitiveContains(command)) }
        items += matches.prefix(command.isEmpty ? 20 : 5).enumerated().map { index, past in
            item(past, score: score - 0.1 - Double(index) * 0.01, section: "Recent Commands")
        }
        return items
    }
}

/// `> brew install wget`, `$ ls`, or anything starting with `brew `.
@MainActor
final class TerminalProvider: ResultProvider {
    func search(_ query: String) async -> [ResultItem] {
        guard Feature.terminal.isOn else { return [] }
        let command: String
        if let first = query.first, first == ">" || first == "$" {
            command = String(query.dropFirst()).trimmingCharacters(in: .whitespaces)
        } else if query.hasPrefix("brew ") {
            command = query
        } else {
            return []
        }
        return Terminal.items(for: command, score: 20)
    }
}

@MainActor
final class TerminalPromptMode: LauncherMode {
    let title = "Shell"
    let placeholder = "Type a command, e.g. brew upgrade"
    let symbol = "terminal"

    func items(for query: String) async -> [ResultItem] {
        Terminal.items(for: query.trimmingCharacters(in: .whitespaces), score: 1)
    }
}

@MainActor
final class TerminalMode: LauncherMode {
    let session: ShellSession
    var title: String { "Shell" }
    let symbol = "terminal"

    init(session: ShellSession) {
        self.session = session
    }

    func makeView(launcher: Launcher) -> AnyView? {
        AnyView(TerminalView(session: session))
    }

    func handleKey(_ event: NSEvent, launcher: Launcher) -> Bool {
        let flags = event.modifierFlags
        if flags.contains(.control), Int(event.keyCode) == kVK_ANSI_C {
            session.stop()
            return true
        }
        if flags.contains(.command), Int(event.keyCode) == kVK_ANSI_R {
            session.start()
            return true
        }
        return false
    }
}

private struct TerminalView: View {
    @ObservedObject var session: ShellSession

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("$ " + session.command)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                if session.isRunning {
                    ProgressView().controlSize(.small)
                    Button("Stop  ⌃C") { session.stop() }
                } else if let code = session.exitCode {
                    Label(code == 0 ? "Done" : "Exit \(code)", systemImage: code == 0 ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(code == 0 ? .green : .red)
                        .font(.system(size: 12, weight: .medium))
                    Button("Run Again  ⌘R") { session.start() }
                }
                Button("Copy Output") {
                    Pasteboard.copy(session.output)
                    HUD.shared.show("Copied output")
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(session.output.isEmpty ? (session.isRunning ? "Running…" : "(no output)") : session.output)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(session.output.isEmpty ? .secondary : .primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                        Color.clear.frame(height: 1).id("bottom")
                    }
                }
                .onChange(of: session.output) { _, _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
    }
}

@MainActor
enum TerminalCommands {
    static let all: [Command] = [
        Command(id: "terminal", title: "Run Shell Command", subtitle: "Or type “> command” anywhere", symbol: "terminal.fill",
                color: .black, keywords: ["shell", "terminal", "command line", "zsh"], accessory: "Shell", feature: .terminal) { $0.push(TerminalPromptMode()) },
    ]
}
