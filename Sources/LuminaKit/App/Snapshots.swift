import AppKit
import SwiftUI

/// Dev hook: `LUMINA_SNAPSHOT=/some/dir open build/Lumina.app` types a few queries,
/// writes a PNG of the panel for each into the directory, then quits.
@MainActor
enum Snapshots {
    static func runIfRequested() -> Bool {
        guard let directory = ProcessInfo.processInfo.environment["LUMINA_SNAPSHOT"] else { return false }
        let launcher = Launcher.shared
        let steps: [(String, () -> Void)] = [
            ("empty", { launcher.show() }),
            ("apps", { launcher.query = "saf" }),
            ("calculator", { launcher.query = "sqrt(2) * 10" }),
            ("units", { launcher.query = "10 km to mi" }),
            ("disabled-window", { launcher.query = "left half" }),
            ("quicklink", { launcher.query = "gh swiftui" }),
            ("shell-prompt", { launcher.query = "> echo hello && sw_vers" }),
            ("shell-output", { launcher.performSelected() }),
            ("brew-outdated", { launcher.pop(); launcher.runCommand("brew-outdated") }),
            ("github-prs", { launcher.pop(); launcher.runCommand("github-my-prs") }),
            ("linear-unconfigured", { launcher.pop(); launcher.runCommand("linear-my-issues") }),
            ("slack-status", { launcher.pop(); launcher.runCommand("slack-status") }),
            ("focus", { launcher.pop(); launcher.runCommand("start-focus") }),
            ("meetings", { launcher.pop(); launcher.query = "meet" }),
        ]
        func run(_ index: Int) {
            guard index < steps.count else {
                launcher.hide()
                for tab in [SettingsTab.features, .extensions, .focus] {
                    let selection = SettingsSelection()
                    selection.tab = tab
                    let view = NSHostingView(rootView: SettingsView(selection: selection))
                    view.frame = NSRect(x: 0, y: 0, width: 760, height: 580)
                    let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
                    window.contentView = view
                    view.layoutSubtreeIfNeeded()
                    if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: directory).appendingPathComponent("settings-\(tab).png"))
                    }
                }
                NSApp.terminate(nil)
                return
            }
            steps[index].1()
            let remote = ["brew", "github"].contains { steps[index].0.hasPrefix($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + (remote ? 6 : 0.9)) {
                if let png = launcher.snapshot()?.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(index)-\(steps[index].0).png"))
                }
                run(index + 1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { run(0) }
        return true
    }
}
