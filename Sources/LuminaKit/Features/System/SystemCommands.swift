import AppKit
import SwiftUI

@MainActor
enum SystemCommands {
    static let all: [Command] = [
        Command(id: "lock-screen", title: "Lock Screen", symbol: "lock.fill", keywords: ["lock"], accessory: "System") { launcher in
            launcher.hide()
            lockScreen()
        },
        Command(id: "sleep", title: "Sleep", symbol: "moon.zzz.fill", color: .indigo, accessory: "System") { launcher in
            launcher.hide()
            Shell.launch("/usr/bin/pmset", ["sleepnow"])
        },
        Command(id: "sleep-displays", title: "Sleep Displays", symbol: "display", color: .indigo, keywords: ["screen off"], accessory: "System") { launcher in
            launcher.hide()
            Shell.launch("/usr/bin/pmset", ["displaysleepnow"])
        },
        Command(id: "restart", title: "Restart", symbol: "arrow.clockwise", color: .orange, keywords: ["reboot"], accessory: "System") { launcher in
            launcher.hide()
            Shell.appleScript("tell application \"loginwindow\" to «event aevtrrst»")
        },
        Command(id: "shut-down", title: "Shut Down", symbol: "power", color: .red, keywords: ["power off", "shutdown"], accessory: "System") { launcher in
            launcher.hide()
            Shell.appleScript("tell application \"loginwindow\" to «event aevtrsdn»")
        },
        Command(id: "log-out", title: "Log Out", symbol: "rectangle.portrait.and.arrow.right", color: .orange, keywords: ["sign out", "logout"], accessory: "System") { launcher in
            launcher.hide()
            Shell.appleScript("tell application \"loginwindow\" to «event aevtlogo»")
        },
        Command(id: "empty-trash", title: "Empty Trash", symbol: "trash.fill", color: .red, accessory: "System") { launcher in
            launcher.hide()
            Shell.appleScript("tell application \"Finder\" to empty trash")
        },
        Command(id: "open-trash", title: "Open Trash", symbol: "trash", accessory: "System") { launcher in
            launcher.hide()
            NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
        },
        Command(id: "toggle-dark-mode", title: "Toggle Dark Mode", symbol: "circle.lefthalf.filled", color: .purple,
                keywords: ["appearance", "light mode", "theme"], accessory: "System") { launcher in
            launcher.hide()
            Shell.appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
        },
        Command(id: "toggle-hidden-files", title: "Toggle Hidden Files", symbol: "eye.slash", keywords: ["finder", "dotfiles", "show hidden"], accessory: "System") { launcher in
            launcher.hide()
            let current = Shell.run("/usr/bin/defaults", ["read", "com.apple.finder", "AppleShowAllFiles"]) ?? "0"
            let show = !(current == "1" || current.lowercased() == "true" || current.lowercased() == "yes")
            Shell.run("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", show ? "true" : "false"])
            Shell.launch("/usr/bin/killall", ["Finder"])
            HUD.shared.show(show ? "Hidden files shown" : "Hidden files hidden", symbol: show ? "eye" : "eye.slash")
        },
        Command(id: "eject-all", title: "Eject All Disks", symbol: "eject.fill", keywords: ["unmount", "drive"], accessory: "System") { launcher in
            launcher.hide()
            Shell.appleScript("tell application \"Finder\" to eject (every disk whose ejectable is true)")
            HUD.shared.show("Ejected all disks", symbol: "eject.fill")
        },
        Command(id: "toggle-mute", title: "Toggle Mute", symbol: "speaker.slash.fill", color: .pink, keywords: ["volume", "sound", "audio"], accessory: "System") { launcher in
            launcher.hide()
            let muted = Shell.appleScript("set m to not (output muted of (get volume settings))\nset volume output muted m\nreturn m as text")
            HUD.shared.show(muted == "true" ? "Muted" : "Unmuted", symbol: muted == "true" ? "speaker.slash.fill" : "speaker.wave.2.fill")
        },
        Command(id: "toggle-wifi", title: "Toggle Wi-Fi", symbol: "wifi", color: .blue, keywords: ["wireless", "network", "airport"], accessory: "System") { launcher in
            launcher.hide()
            toggleWiFi()
        },
        Command(id: "screen-saver", title: "Start Screen Saver", symbol: "sparkles.tv", color: .teal, accessory: "System") { launcher in
            launcher.hide()
            Shell.launch("/usr/bin/open", ["-a", "ScreenSaverEngine"])
        },
    ]

    private static func lockScreen() {
        typealias LockFunction = @convention(c) () -> Int32
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let symbol = dlsym(handle, "SACLockScreenImmediate") {
            _ = unsafeBitCast(symbol, to: LockFunction.self)()
        } else {
            Shell.launch("/usr/bin/pmset", ["displaysleepnow"])
        }
    }

    private static func toggleWiFi() {
        let ports = Shell.run("/usr/sbin/networksetup", ["-listallhardwareports"]) ?? ""
        let lines = ports.components(separatedBy: .newlines)
        var device = "en0"
        if let index = lines.firstIndex(where: { $0.contains("Wi-Fi") || $0.contains("AirPort") }), index + 1 < lines.count {
            device = lines[index + 1].replacingOccurrences(of: "Device:", with: "").trimmingCharacters(in: .whitespaces)
        }
        let status = Shell.run("/usr/sbin/networksetup", ["-getairportpower", device]) ?? ""
        let turnOn = status.hasSuffix("Off")
        Shell.run("/usr/sbin/networksetup", ["-setairportpower", device, turnOn ? "on" : "off"])
        HUD.shared.show(turnOn ? "Wi-Fi On" : "Wi-Fi Off", symbol: turnOn ? "wifi" : "wifi.slash")
    }
}

@MainActor
enum UtilityCommands {
    private static var caffeinate: Process?

    static let all: [Command] = [
        Command(id: "color-picker", title: "Pick Color", subtitle: "Copy hex of any pixel on screen", symbol: "eyedropper",
                color: .pink, keywords: ["color picker", "eyedropper", "hex"], accessory: "Utility") { launcher in
            launcher.hide()
            NSColorSampler().show { color in
                guard let rgb = color?.usingColorSpace(.sRGB) else { return }
                let hex = String(format: "#%02X%02X%02X", Int(round(rgb.redComponent * 255)),
                                 Int(round(rgb.greenComponent * 255)), Int(round(rgb.blueComponent * 255)))
                MainActor.assumeIsolated {
                    Pasteboard.copy(hex)
                    HUD.shared.show("Copied \(hex)", symbol: "eyedropper")
                }
            }
        },
        Command(id: "screenshot", title: "Capture Screenshot", subtitle: "Selection to clipboard", symbol: "camera.viewfinder",
                color: .gray, keywords: ["screen capture", "snip"], accessory: "Utility") { launcher in
            launcher.hide()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { Shell.launch("/usr/sbin/screencapture", ["-i", "-c"]) }
        },
        Command(id: "generate-uuid", title: "Generate UUID", symbol: "number", color: .teal, keywords: ["guid", "random id"], accessory: "Utility") { launcher in
            launcher.copy(UUID().uuidString, message: "Copied new UUID")
        },
        Command(id: "toggle-caffeinate", title: "Toggle Keep Awake", subtitle: "Prevent the Mac from sleeping", symbol: "cup.and.saucer.fill",
                color: .brown, keywords: ["caffeinate", "amphetamine", "awake", "no sleep"], accessory: "Utility") { launcher in
            launcher.hide()
            if let process = caffeinate, process.isRunning {
                process.terminate()
                caffeinate = nil
                HUD.shared.show("Keep Awake off", symbol: "cup.and.saucer")
            } else {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
                process.arguments = ["-dimsu"]
                try? process.run()
                caffeinate = process
                HUD.shared.show("Keep Awake on", symbol: "cup.and.saucer.fill")
            }
        },
        Command(id: "ip-address", title: "IP Address", symbol: "network", color: .blue, keywords: ["ip", "public ip", "local ip"], accessory: "Utility") { launcher in
            launcher.push(IPAddressMode())
        },
        Command(id: "lorem-ipsum", title: "Copy Lorem Ipsum", symbol: "text.alignleft", keywords: ["placeholder text", "dummy"], accessory: "Utility") { launcher in
            launcher.copy("Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat.")
        },
    ]
}

@MainActor
final class IPAddressMode: LauncherMode {
    let title = "IP Address"
    let symbol = "network"
    private var publicIP: String?

    func search(_ query: String, update: @escaping @MainActor ([ResultItem]) -> Void) async {
        update(items())
        guard publicIP == nil, let url = URL(string: "https://api.ipify.org"),
              let (data, _) = try? await URLSession.shared.data(from: url) else { return }
        publicIP = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Task.isCancelled else { return }
        update(items())
    }

    private func items() -> [ResultItem] {
        var result: [ResultItem] = []
        for (name, address) in Self.localAddresses() {
            result.append(row(title: address, subtitle: "Local · \(name)"))
        }
        result.append(row(title: publicIP ?? "Looking up…", subtitle: "Public"))
        return result
    }

    private func row(title: String, subtitle: String) -> ResultItem {
        ResultItem(id: "ip:" + subtitle, title: title, subtitle: subtitle, icon: .symbol("network", .blue), recordsUsage: false,
                   actions: [.copy(title), .paste(title)])
    }

    private static func localAddresses() -> [(String, String)] {
        var result: [(String, String)] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return result }
        defer { freeifaddrs(pointer) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = entry.pointee
            guard let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: interface.ifa_name)
            guard name != "lo0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            result.append((name, String(cString: host)))
        }
        return result
    }
}
