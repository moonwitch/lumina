import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppIndex.shared.refreshIfNeeded()
        ClipboardHistory.shared.start()
        HotKeyCenter.shared.reload()

        Settings.shared.$data
            .map(\.showMenuBarIcon)
            .removeDuplicates()
            .sink { [weak self] show in self?.setStatusItemVisible(show) }
            .store(in: &cancellables)

        if Snapshots.runIfRequested() { return }

        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "hasLaunched") {
            defaults.set(true, forKey: "hasLaunched")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                Launcher.shared.show()
                HUD.shared.show("Press \(Settings.shared.data.launcherHotkey.display) to open Lumina", symbol: "sparkle")
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Launcher.shared.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        ScratchpadWindowController.shared.saveIfCreated()
    }

    // MARK: - Menu bar

    private func setStatusItemVisible(_ visible: Bool) {
        guard visible else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "sparkle.magnifyingglass", accessibilityDescription: "Lumina")
            ?? NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Lumina")

        let menu = NSMenu()
        menu.addItem(withTitle: "Open Lumina", action: #selector(openLauncher), keyEquivalent: "")
        menu.addItem(withTitle: "Clipboard History", action: #selector(openClipboard), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Lumina", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
        item.menu = menu
        statusItem = item
    }

    @objc private func openLauncher() { Launcher.shared.show() }
    @objc private func openClipboard() { Launcher.shared.push(ClipboardMode()) }
    @objc private func openSettings() { SettingsWindowController.shared.show() }
    @objc private func quit() { NSApp.terminate(nil) }
}
