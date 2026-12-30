import SwiftUI

/// A built-in action that can be searched, run from the launcher, or bound to a hotkey.
struct Command {
    let id: String
    let title: String
    var subtitle: String? = nil
    let symbol: String
    var color: Color = .gray
    var keywords: [String] = []
    var accessory = "Command"
    /// Hidden when this feature is switched off.
    var feature: Feature? = nil
    let run: @MainActor (Launcher) -> Void

    var item: ResultItem {
        ResultItem(
            id: "cmd:" + id, title: title, subtitle: subtitle, icon: .symbol(symbol, color),
            accessory: accessory, keywords: keywords,
            actions: [ItemAction(title: "Run Command", symbol: "play.fill", perform: run)]
        )
    }
}

@MainActor
enum CommandRegistry {
    static let all: [Command] = LuminaCommands.all + TerminalCommands.all + FocusCommands.all + MeetingCommands.all
        + HomebrewCommands.all + GitHubCommands.all + LinearCommands.all + JiraCommands.all
        + SlackCommands.all + GmailCommands.all + GoogleTasksCommands.all
        + tag(SystemCommands.all, .systemCommands) + tag(WindowCommands.all, .windowManagement) + tag(UtilityCommands.all, .utilities)

    private static func tag(_ commands: [Command], _ feature: Feature) -> [Command] {
        commands.map { var command = $0; command.feature = feature; return command }
    }

    /// Commands whose feature is switched on.
    static var enabled: [Command] {
        let settings = Settings.shared.data
        return all.filter { $0.feature.map(settings.isOn) ?? true }
    }

    static func command(id: String) -> Command? {
        enabled.first { $0.id == id }
    }
}

@MainActor
final class CommandsProvider: ResultProvider {
    func search(_ query: String) async -> [ResultItem] {
        CommandRegistry.enabled.compactMap { $0.item.matching(query, weight: 0.97) }
    }

    func suggestionCandidates() -> [ResultItem] {
        CommandRegistry.enabled.map(\.item)
    }
}
