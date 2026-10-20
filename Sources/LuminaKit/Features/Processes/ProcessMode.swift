import AppKit
import Darwin

/// Running apps sorted by memory, with quit and force quit.
@MainActor
final class ProcessMode: LauncherMode {
    let title = "Quit Applications"
    let placeholder = "Search running apps…"
    let symbol = "xmark.octagon"

    func items(for query: String) async -> [ResultItem] {
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy != .prohibited && $0 != .current && $0.localizedName != nil
                && !($0.bundleURL?.path.hasPrefix("/System/Library/") ?? false)
        }
        let items = apps
            .map { ($0, Self.memoryFootprint($0.processIdentifier)) }
            .sorted { $0.1 > $1.1 }
            .map { item(for: $0.0, memory: $0.1) }
        return filterItems(items, query)
    }

    private func item(for app: NSRunningApplication, memory: UInt64) -> ResultItem {
        let memoryText = ByteCountFormatter.string(fromByteCount: Int64(memory), countStyle: .memory)
        let icon: ItemIcon = app.bundleURL.map { .file($0.path) } ?? .symbol("gearshape", .gray)
        var actions = [
            ItemAction(title: "Quit", symbol: "xmark.circle") { launcher in
                app.terminate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { launcher.refresh() }
            },
            ItemAction(title: "Force Quit", symbol: "bolt.circle") { launcher in
                app.forceTerminate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { launcher.refresh() }
            },
        ]
        if let path = app.bundleURL?.path { actions.append(.revealInFinder(path)) }
        return ResultItem(
            id: "process:\(app.processIdentifier)", title: app.localizedName ?? "Unknown",
            subtitle: "PID \(app.processIdentifier)", icon: icon, accessory: memoryText, recordsUsage: false,
            actions: actions
        )
    }

    private static func memoryFootprint(_ pid: pid_t) -> UInt64 {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        return result == 0 ? info.ri_phys_footprint : 0
    }
}
