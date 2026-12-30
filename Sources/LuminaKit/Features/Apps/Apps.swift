import AppKit

struct AppEntry: Sendable {
    let name: String
    let path: String
    let keywords: [String]
}

/// Installed applications, rescanned in the background when the launcher opens.
@MainActor
final class AppIndex: ObservableObject {
    static let shared = AppIndex()

    @Published private(set) var apps: [AppEntry] = []
    private var lastScan = Date.distantPast
    private var scanning = false

    func refreshIfNeeded(force: Bool = false) {
        guard !scanning, force || Date().timeIntervalSince(lastScan) > 60 else { return }
        scanning = true
        Task {
            let found = await Task.detached(priority: .utility) { AppIndex.scan() }.value
            apps = found
            lastScan = Date()
            scanning = false
            if Launcher.shared.isVisible { Launcher.shared.refresh() }
        }
    }

    nonisolated static func scan() -> [AppEntry] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let roots = ["/Applications", "/System/Applications", "/System/Library/CoreServices/Applications", "\(home)/Applications"]
        var seen = Set<String>()
        var result: [AppEntry] = []

        func add(_ url: URL) {
            let path = url.resolvingSymlinksInPath().path
            guard seen.insert(path).inserted else { return }
            var name = fm.displayName(atPath: path)
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            let fileName = url.deletingPathExtension().lastPathComponent
            var keywords = fileName == name ? [] : [fileName]
            if let bundleName = Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleName") as? String,
               bundleName != name, !keywords.contains(bundleName) {
                keywords.append(bundleName)
            }
            if name == "System Settings" { keywords += ["preferences", "system preferences"] }
            result.append(AppEntry(name: name, path: path, keywords: keywords))
        }

        for root in roots {
            // The enumerator skips symlinked bundles such as /Applications/Safari.app.
            for name in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where name.hasSuffix(".app") {
                add(URL(fileURLWithPath: root).appendingPathComponent(name))
            }
            guard let enumerator = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil,
                                                 options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in enumerator {
                if url.pathExtension == "app" {
                    add(url)
                } else if enumerator.level >= 3 {
                    enumerator.skipDescendants()
                }
            }
        }
        add(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

@MainActor
final class AppsProvider: ResultProvider {
    static func visibleApps(_ apps: [AppEntry], hiddenPaths: [String]) -> [AppEntry] {
        let hidden = Set(hiddenPaths)
        return apps.filter { !hidden.contains($0.path) }
    }

    private var visibleApps: [AppEntry] {
        Self.visibleApps(AppIndex.shared.apps, hiddenPaths: Settings.shared.data.hiddenAppPaths)
    }

    func search(_ query: String) async -> [ResultItem] {
        visibleApps.compactMap { item(for: $0).matching(query) }
    }

    func suggestionCandidates() -> [ResultItem] {
        visibleApps.map(item(for:))
    }

    private func item(for app: AppEntry) -> ResultItem {
        let url = URL(fileURLWithPath: app.path)
        return ResultItem(
            id: "app:" + app.path, title: app.name, icon: .file(app.path), accessory: "Application",
            keywords: app.keywords,
            actions: [
                ItemAction(title: "Open Application", symbol: "arrow.up.forward.app") { launcher in
                    launcher.hide()
                    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                },
                .revealInFinder(app.path),
                .copy(app.path, title: "Copy Path"),
                ItemAction(title: "Quit Application", symbol: "xmark.circle") { launcher in
                    launcher.hide()
                    NSWorkspace.shared.runningApplications
                        .filter { $0.bundleURL?.path == app.path }
                        .forEach { $0.terminate() }
                },
                ItemAction(title: "Uninstall with Pearcleaner", symbol: "trash") { launcher in
                    launcher.hide()
                    Pearcleaner.open(appPath: app.path)
                },
                ItemAction(title: "Hide from Lumina", symbol: "eye.slash") { launcher in
                    if !Settings.shared.data.hiddenAppPaths.contains(app.path) {
                        Settings.shared.data.hiddenAppPaths.append(app.path)
                    }
                    launcher.refresh()
                },
            ]
        )
    }
}

@MainActor
enum Pearcleaner {
    static func uninstallURL(appPath: String) -> URL? {
        var components = URLComponents()
        components.scheme = "pear"
        components.host = "uninstallApp"
        components.queryItems = [URLQueryItem(name: "path", value: appPath)]
        return components.url
    }

    static func open(appPath: String) {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.alienator88.Pearcleaner") else {
            HUD.shared.show("Pearcleaner is not installed", symbol: "exclamationmark.circle")
            return
        }
        guard let url = uninstallURL(appPath: appPath) else {
            HUD.shared.show("Could not open Pearcleaner", symbol: "exclamationmark.circle")
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil {
                DispatchQueue.main.async {
                    HUD.shared.show("Could not open Pearcleaner", symbol: "exclamationmark.circle")
                }
            }
        }
    }
}

/// Common System Settings panes, so "bluetooth" or "displays" opens the right page.
@MainActor
final class SystemSettingsProvider: ResultProvider {
    private static let panes: [(String, String, String, [String])] = [
        ("Wi-Fi", "com.apple.wifi-settings-extension", "wifi", ["wireless", "network"]),
        ("Bluetooth", "com.apple.BluetoothSettings", "dot.radiowaves.left.and.right", []),
        ("Network", "com.apple.Network-Settings.extension", "network", ["ethernet", "vpn"]),
        ("Displays", "com.apple.Displays-Settings.extension", "display", ["monitor", "resolution", "screen"]),
        ("Sound", "com.apple.Sound-Settings.extension", "speaker.wave.2.fill", ["audio", "volume", "output"]),
        ("Keyboard", "com.apple.Keyboard-Settings.extension", "keyboard", ["shortcuts", "input"]),
        ("Trackpad", "com.apple.Trackpad-Settings.extension", "rectangle.and.hand.point.up.left", []),
        ("Mouse", "com.apple.Mouse-Settings.extension", "computermouse", []),
        ("Battery", "com.apple.Battery-Settings.extension", "battery.100", ["power", "energy"]),
        ("Privacy & Security", "com.apple.settings.PrivacySecurity.extension", "hand.raised.fill", ["permissions", "accessibility"]),
        ("Notifications", "com.apple.Notifications-Settings.extension", "bell.badge.fill", []),
        ("General", "com.apple.systempreferences.GeneralSettings", "gearshape", []),
        ("Appearance", "com.apple.Appearance-Settings.extension", "circle.lefthalf.filled", ["dark mode", "theme"]),
        ("Desktop & Dock", "com.apple.Desktop-Settings.extension", "dock.rectangle", ["dock", "mission control"]),
        ("Users & Groups", "com.apple.Users-Groups-Settings.extension", "person.2.fill", ["accounts"]),
        ("Accessibility", "com.apple.Accessibility-Settings.extension", "accessibility", []),
        ("Software Update", "com.apple.Software-Update-Settings.extension", "arrow.triangle.2.circlepath", ["update", "upgrade"]),
        ("Storage", "com.apple.settings.Storage", "internaldrive", ["disk", "space"]),
        ("Login Items", "com.apple.LoginItems-Settings.extension", "list.bullet", ["startup"]),
        ("Lock Screen", "com.apple.Lock-Screen-Settings.extension", "lock.fill", []),
    ]

    private lazy var items: [ResultItem] = Self.panes.map { name, id, symbol, keywords in
        ResultItem(
            id: "pane:" + id, title: name, subtitle: "System Settings", icon: .symbol(symbol, .gray),
            accessory: "Settings Pane", keywords: keywords,
            actions: [.open(URL(string: "x-apple.systempreferences:" + id)!, title: "Open Settings Pane")]
        )
    }

    func search(_ query: String) async -> [ResultItem] {
        items.compactMap { $0.matching(query, weight: 0.85) }
    }

    func suggestionCandidates() -> [ResultItem] { items }
}
