import AppKit

/// macOS has no public Do Not Disturb API, so Lumina runs two Shortcuts you create once
/// (each with a single "Set Focus" action), named in Settings → Focus.
@MainActor
enum DoNotDisturb {
    private static let stateKey = "dndOn"
    private static var knownShortcuts: Set<String>?

    static var isOn: Bool { UserDefaults.standard.bool(forKey: stateKey) }

    static func shortcutNames(refresh: Bool = false) -> Set<String> {
        if refresh || knownShortcuts == nil {
            knownShortcuts = Set((Shell.run("/usr/bin/shortcuts", ["list"]) ?? "").components(separatedBy: .newlines))
        }
        return knownShortcuts ?? []
    }

    static var isSetUp: Bool {
        let settings = Settings.shared.data
        let names = shortcutNames()
        return names.contains(settings.dndOnShortcut) && names.contains(settings.dndOffShortcut)
    }

    @discardableResult
    static func set(_ on: Bool, quiet: Bool = false) -> Bool {
        let settings = Settings.shared.data
        let name = on ? settings.dndOnShortcut : settings.dndOffShortcut
        guard shortcutNames().contains(name) || shortcutNames(refresh: true).contains(name) else {
            HUD.shared.show("Create a Shortcut named “\(name)” — see Settings → Focus", symbol: "moon")
            return false
        }
        Shell.launch("/usr/bin/shortcuts", ["run", name])
        UserDefaults.standard.set(on, forKey: stateKey)
        if !quiet { HUD.shared.show(on ? "Do Not Disturb on" : "Do Not Disturb off", symbol: on ? "moon.fill" : "moon") }
        return true
    }
}

/// A timed focus session: Do Not Disturb, hidden distracting apps, a menu bar countdown,
/// and optionally a Slack status.
@MainActor
final class FocusSession {
    static let shared = FocusSession()

    private(set) var endDate: Date?
    private var timer: Timer?
    private var statusItem: NSStatusItem?
    private var activationObserver: NSObjectProtocol?
    private var setSlackStatus = false

    var isActive: Bool { endDate != nil }

    var remaining: TimeInterval { max(0, endDate?.timeIntervalSinceNow ?? 0) }

    var remainingText: String {
        let seconds = Int(remaining.rounded())
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    func start(minutes: Int) {
        if isActive { stop(completed: false, quiet: true) }
        let end = Date().addingTimeInterval(Double(minutes) * 60)
        endDate = end
        DoNotDisturb.set(true, quiet: true)
        hideBlockedApps()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { FocusSession.shared.blockIfNeeded(app) }
        }
        if Settings.shared.data.focusSetsSlackStatus, Feature.slack.isOn, Slack.isConfigured {
            setSlackStatus = true
            SlackStatusMode.apply(text: "Focusing", emoji: ":dart:", until: end, message: "Focus for \(minutes) min · Slack status set")
        } else {
            HUD.shared.show("Focus for \(minutes) min", symbol: "target")
        }
        showStatusItem()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { FocusSession.shared.tick() }
        }
    }

    func extend(minutes: Int) {
        guard let endDate else { return }
        self.endDate = endDate.addingTimeInterval(Double(minutes) * 60)
        tick()
        HUD.shared.show("Added \(minutes) min — \(remainingText) left", symbol: "plus.circle")
    }

    func stop(completed: Bool, quiet: Bool = false) {
        guard isActive else { return }
        endDate = nil
        timer?.invalidate()
        timer = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
        DoNotDisturb.set(false, quiet: true)
        if setSlackStatus {
            setSlackStatus = false
            Task { try? await Slack.setStatus(text: "", emoji: "", until: nil) }
        }
        guard !quiet else { return }
        if completed { NSSound(named: "Glass")?.play() }
        HUD.shared.show(completed ? "Focus session complete" : "Focus session ended", symbol: completed ? "checkmark.seal.fill" : "stop.circle")
    }

    private func tick() {
        guard isActive else { return }
        if remaining <= 0 {
            stop(completed: true)
            return
        }
        statusItem?.button?.title = " " + remainingText
    }

    private func blockedPaths() -> Set<String> { Set(Settings.shared.data.focusBlockedApps) }

    private func hideBlockedApps() {
        let blocked = blockedPaths()
        NSWorkspace.shared.runningApplications
            .filter { $0.bundleURL.map { blocked.contains($0.path) } ?? false }
            .forEach { $0.hide() }
    }

    private func blockIfNeeded(_ app: NSRunningApplication?) {
        guard isActive, let app, let path = app.bundleURL?.path, blockedPaths().contains(path) else { return }
        app.hide()
        HUD.shared.show("\(app.localizedName ?? "That app") is blocked — \(remainingText) of focus left", symbol: "hand.raised.fill")
    }

    private func showStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "target", accessibilityDescription: "Focus")
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        item.button?.title = " " + remainingText
        let menu = NSMenu()
        let add = NSMenuItem(title: "Add 10 Minutes", action: #selector(FocusMenuTarget.addTime), keyEquivalent: "")
        let stop = NSMenuItem(title: "Stop Focus Session", action: #selector(FocusMenuTarget.stop), keyEquivalent: "")
        [add, stop].forEach { $0.target = FocusMenuTarget.shared; menu.addItem($0) }
        item.menu = menu
        statusItem = item
    }
}

private final class FocusMenuTarget: NSObject {
    static let shared = FocusMenuTarget()
    @objc func addTime() { MainActor.assumeIsolated { FocusSession.shared.extend(minutes: 10) } }
    @objc func stop() { MainActor.assumeIsolated { FocusSession.shared.stop(completed: false) } }
}

@MainActor
final class FocusMode: LauncherMode {
    let title = "Focus Session"
    let placeholder = "Minutes, e.g. 45"
    let symbol = "target"

    func items(for query: String) async -> [ResultItem] {
        let session = FocusSession.shared
        if session.isActive {
            return [
                ResultItem(id: "focus:stop", title: "Stop Focus Session", subtitle: "\(session.remainingText) left",
                           icon: .symbol("stop.circle.fill", .red), recordsUsage: false,
                           actions: [ItemAction(title: "Stop", symbol: "stop.fill") { $0.hide(); session.stop(completed: false) }]),
                ResultItem(id: "focus:extend", title: "Add 10 Minutes", icon: .symbol("plus.circle.fill", .orange), recordsUsage: false,
                           actions: [ItemAction(title: "Add Time", symbol: "plus") { $0.hide(); session.extend(minutes: 10) }]),
            ]
        }
        let blocked = Settings.shared.data.focusBlockedApps.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
        let subtitle = blocked.isEmpty ? "Do Not Disturb" : "Do Not Disturb · blocks \(blocked.joined(separator: ", "))"
        var minutes = [25, 50, 90, 15]
        if let custom = Int(query.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "m", with: "")), custom > 0, custom <= 600 {
            minutes = [custom]
        }
        return minutes.map { value in
            ResultItem(id: "focus:\(value)", title: "Focus for \(value) minutes", subtitle: subtitle,
                       icon: .symbol("target", .orange), recordsUsage: false,
                       actions: [ItemAction(title: "Start Focus", symbol: "play.fill") { launcher in
                           launcher.hide()
                           session.start(minutes: value)
                       }])
        }
    }
}

@MainActor
enum FocusCommands {
    static let all: [Command] = [
        Command(id: "start-focus", title: "Start Focus Session", symbol: "target", color: .orange,
                keywords: ["focus", "pomodoro", "timer", "deep work"], accessory: "Focus", feature: .focus) { $0.push(FocusMode()) },
        Command(id: "stop-focus", title: "Stop Focus Session", symbol: "stop.circle.fill", color: .orange,
                keywords: ["focus", "end"], accessory: "Focus", feature: .focus) { launcher in
            launcher.hide()
            FocusSession.shared.stop(completed: false)
        },
        Command(id: "toggle-dnd", title: "Toggle Do Not Disturb", symbol: "moon.fill", color: .indigo,
                keywords: ["dnd", "focus", "notifications", "quiet"], accessory: "Focus", feature: .focus) { launcher in
            launcher.hide()
            DoNotDisturb.set(!DoNotDisturb.isOn)
        },
    ]
}
