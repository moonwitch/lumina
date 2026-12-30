import Foundation
import ServiceManagement

struct Quicklink: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var keyword: String
    /// URL template; `{query}` is replaced by the search text.
    var url: String

    var needsQuery: Bool { url.contains("{query}") }

    func url(for query: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query
        return URL(string: url.replacingOccurrences(of: "{query}", with: encoded))
    }

    static let defaults: [Quicklink] = [
        Quicklink(name: "Google", keyword: "g", url: "https://www.google.com/search?q={query}"),
        Quicklink(name: "DuckDuckGo", keyword: "d", url: "https://duckduckgo.com/?q={query}"),
        Quicklink(name: "Ask Claude", keyword: "ai", url: "https://claude.ai/new?q={query}"),
        Quicklink(name: "GitHub", keyword: "gh", url: "https://github.com/search?q={query}"),
        Quicklink(name: "YouTube", keyword: "yt", url: "https://www.youtube.com/results?search_query={query}"),
        Quicklink(name: "Wikipedia", keyword: "w", url: "https://en.wikipedia.org/wiki/Special:Search?search={query}"),
        Quicklink(name: "Google Maps", keyword: "maps", url: "https://www.google.com/maps/search/{query}"),
        Quicklink(name: "Translate", keyword: "tr", url: "https://translate.google.com/?sl=auto&tl=en&text={query}&op=translate"),
        Quicklink(name: "Define Word", keyword: "def", url: "dict://{query}"),
    ]
}

struct Snippet: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var keyword: String
    /// Supports {date}, {time}, {datetime}, {clipboard} and {uuid}.
    var text: String

    var expanded: String {
        let now = Date()
        return text
            .replacingOccurrences(of: "{date}", with: now.formatted(date: .abbreviated, time: .omitted))
            .replacingOccurrences(of: "{time}", with: now.formatted(date: .omitted, time: .shortened))
            .replacingOccurrences(of: "{datetime}", with: now.formatted(date: .abbreviated, time: .shortened))
            .replacingOccurrences(of: "{clipboard}", with: NSPasteboardString.current)
            .replacingOccurrences(of: "{uuid}", with: UUID().uuidString)
    }

    static let defaults: [Snippet] = [
        Snippet(name: "Today's Date", keyword: "date", text: "{date}"),
        Snippet(name: "Shrug", keyword: "shrug", text: "¯\\_(ツ)_/¯"),
    ]
}

enum CalendarSource: String, Codable, CaseIterable {
    case macOS, google

    var title: String { self == .google ? "Google Calendar" : "macOS Calendar" }
}

struct SettingsData: Codable, Equatable {
    var launcherHotkey: Hotkey = .defaultLauncher
    var commandHotkeys: [String: Hotkey] = [:]
    var quicklinks: [Quicklink] = Quicklink.defaults
    var snippets: [Snippet] = Snippet.defaults
    var defaultSearchKeyword = "g"
    var features: [String: Bool] = [:]
    var clipboardHistoryLimit = 200
    var showMenuBarIcon = true
    var jiraSite = ""
    var jiraEmail = ""
    var googleClientID = ""
    var calendarSource: CalendarSource = .macOS
    var hiddenAppPaths: [String] = []
    var focusBlockedApps: [String] = []
    var focusSetsSlackStatus = true
    var dndOnShortcut = "Lumina DND On"
    var dndOffShortcut = "Lumina DND Off"

    init() {}

    func isOn(_ feature: Feature) -> Bool {
        features[feature.rawValue] ?? feature.enabledByDefault
    }

    // Decodes field by field so settings saved by older versions keep working.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SettingsData()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        launcherHotkey = value(.launcherHotkey, d.launcherHotkey)
        commandHotkeys = value(.commandHotkeys, d.commandHotkeys)
        quicklinks = value(.quicklinks, d.quicklinks)
        snippets = value(.snippets, d.snippets)
        defaultSearchKeyword = value(.defaultSearchKeyword, d.defaultSearchKeyword)
        features = value(.features, d.features)
        clipboardHistoryLimit = value(.clipboardHistoryLimit, d.clipboardHistoryLimit)
        showMenuBarIcon = value(.showMenuBarIcon, d.showMenuBarIcon)
        jiraSite = value(.jiraSite, d.jiraSite)
        jiraEmail = value(.jiraEmail, d.jiraEmail)
        googleClientID = value(.googleClientID, d.googleClientID)
        calendarSource = value(.calendarSource, d.calendarSource)
        hiddenAppPaths = value(.hiddenAppPaths, d.hiddenAppPaths)
        focusBlockedApps = value(.focusBlockedApps, d.focusBlockedApps)
        focusSetsSlackStatus = value(.focusSetsSlackStatus, d.focusSetsSlackStatus)
        dndOnShortcut = value(.dndOnShortcut, d.dndOnShortcut)
        dndOffShortcut = value(.dndOffShortcut, d.dndOffShortcut)
    }

    var defaultSearchEngine: Quicklink {
        quicklinks.first { $0.keyword == defaultSearchKeyword && $0.needsQuery } ?? Quicklink.defaults[0]
    }
}

@MainActor
final class Settings: ObservableObject {
    static let shared = Settings()

    @Published var data: SettingsData {
        didSet {
            guard data != oldValue else { return }
            save()
            if data.googleClientID != oldValue.googleClientID { GoogleAuth.shared.signOut() }
            if data.launcherHotkey != oldValue.launcherHotkey || data.commandHotkeys != oldValue.commandHotkeys
                || data.features != oldValue.features {
                HotKeyCenter.shared.reload()
            }
            if Launcher.shared.isVisible { Launcher.shared.refresh() }
        }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Lumina: launch at login failed: \(error)")
            }
        }
    }

    private let key = "settings"

    private init() {
        if let raw = UserDefaults.standard.data(forKey: key), let decoded = try? JSONDecoder().decode(SettingsData.self, from: raw) {
            data = decoded
        } else {
            data = SettingsData()
        }
    }

    private func save() {
        if let raw = try? JSONEncoder().encode(data) {
            UserDefaults.standard.set(raw, forKey: key)
        }
    }
}
