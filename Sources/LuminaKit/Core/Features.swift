import Foundation

/// Every feature can be switched off in Settings → Features. Extras start off.
enum Feature: String, CaseIterable, Identifiable {
    case clipboard, snippets, quicklinks, calculator, currency, emoji, scratchpad, calendar
    case scripts, terminal, systemCommands, focus
    case homebrew, github, linear, jira, slack, gmail, meetings, googleTasks
    case windowManagement, fileSearch, quitApps, utilities, inlineEmoji

    enum Group: String, CaseIterable {
        case core = "Core", extensions = "Extensions", extras = "Extras"
    }

    var id: String { rawValue }

    var group: Group {
        switch self {
        case .homebrew, .github, .linear, .jira, .slack, .gmail, .meetings, .googleTasks: return .extensions
        case .windowManagement, .fileSearch, .quitApps, .utilities, .inlineEmoji: return .extras
        default: return .core
        }
    }

    var enabledByDefault: Bool { group != .extras && self != .googleTasks }

    var title: String {
        switch self {
        case .clipboard: return "Clipboard History"
        case .snippets: return "Snippets"
        case .quicklinks: return "Quicklinks"
        case .calculator: return "Calculator & Unit Conversion"
        case .currency: return "Currency Conversion"
        case .emoji: return "Emoji Picker"
        case .scratchpad: return "Scratchpad"
        case .calendar: return "Calendar"
        case .scripts: return "Script Commands"
        case .terminal: return "Shell Commands"
        case .systemCommands: return "System Commands"
        case .focus: return "Focus & Do Not Disturb"
        case .homebrew: return "Homebrew"
        case .github: return "GitHub"
        case .linear: return "Linear"
        case .jira: return "Jira"
        case .slack: return "Slack"
        case .gmail: return "Gmail"
        case .meetings: return "Google Meet & Zoom"
        case .googleTasks: return "Google Tasks"
        case .windowManagement: return "Window Management"
        case .fileSearch: return "File Search"
        case .quitApps: return "Quit Applications"
        case .utilities: return "Utilities"
        case .inlineEmoji: return "Inline Emoji (:name)"
        }
    }

    var summary: String {
        switch self {
        case .clipboard: return "Searchable history of text, images and files you copy"
        case .snippets: return "Saved text you paste from the launcher"
        case .quicklinks: return "Keyword searches like “gh swiftui”"
        case .calculator: return "Math and units: “2^10”, “10 km to mi”"
        case .currency: return "“100 usd to eur”, using ECB rates"
        case .emoji: return "Search and paste emoji"
        case .scratchpad: return "Persistent quick notes"
        case .calendar: return "Google or macOS Calendar, upcoming meetings and My Schedule"
        case .scripts: return "Your shell scripts as commands"
        case .terminal: return "Type “> brew install wget” to run it with live output"
        case .systemCommands: return "Lock, sleep, restart, empty trash, dark mode, Wi-Fi…"
        case .focus: return "Timed focus sessions, Do Not Disturb, app blocking"
        case .homebrew: return "Search, install, upgrade packages"
        case .github: return "Your PRs, review requests, issues and repos (uses gh)"
        case .linear: return "Your issues, search, create"
        case .jira: return "Assigned issues, search, open by key"
        case .slack: return "Jump to channels and DMs, set status"
        case .gmail: return "Unread mail and search"
        case .meetings: return "New Meet or Zoom meeting, join the next one"
        case .googleTasks: return "Read your tasks and due dates from Google"
        case .windowManagement: return "Halves, thirds, maximize, next display"
        case .fileSearch: return "Spotlight file results in the root search"
        case .quitApps: return "Running apps by memory, quit or force quit"
        case .utilities: return "Color picker, screenshot, UUID, keep awake, IP address"
        case .inlineEmoji: return "Emoji results when the query starts with “:”"
        }
    }

    @MainActor var isOn: Bool { Settings.shared.data.isOn(self) }
}
