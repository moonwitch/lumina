import Foundation

@MainActor
enum Brew {
    static var path: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func run(_ arguments: [String]) async throws -> String {
        guard let path else { throw APIError("Homebrew isn't installed — see brew.sh") }
        return try await Shell.tool(path, arguments)
    }

    struct Package {
        let name: String
        let isCask: Bool
        var version: String?
        var newVersion: String?
    }

    static func installed() async throws -> [Package] {
        async let formulae = run(["list", "--formula", "--versions"])
        async let casks = run(["list", "--cask", "--versions"])
        func parse(_ output: String, cask: Bool) -> [Package] {
            output.split(separator: "\n").map { line in
                let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
                return Package(name: parts[0], isCask: cask, version: parts.count > 1 ? parts[1] : nil)
            }
        }
        return try await parse(formulae, cask: false) + parse(casks, cask: true)
    }

    static func outdated() async throws -> [Package] {
        struct Response: Decodable {
            struct Entry: Decodable {
                let name: String
                let installed_versions: [String]?
                let current_version: String?
            }
            let formulae: [Entry]
            let casks: [Entry]
        }
        let response = try HTTP.decode(Response.self, from: Data(try await run(["outdated", "--json=v2"]).utf8))
        return response.formulae.map { Package(name: $0.name, isCask: false, version: $0.installed_versions?.last, newVersion: $0.current_version) }
            + response.casks.map { Package(name: $0.name, isCask: true, version: $0.installed_versions?.last, newVersion: $0.current_version) }
    }

    static func search(_ query: String) async throws -> [Package] {
        async let formulae = run(["search", "--formula", query])
        async let casks = run(["search", "--cask", query])
        func parse(_ output: String, cask: Bool) -> [Package] {
            output.split(separator: "\n").map(String.init)
                .filter { !$0.hasPrefix("==>") && !$0.isEmpty && !$0.hasPrefix("No ") }
                .map { Package(name: $0.trimmingCharacters(in: .whitespaces), isCask: cask) }
        }
        let found = (try? await parse(formulae, cask: false)) ?? []
        let foundCasks = (try? await parse(casks, cask: true)) ?? []
        return (found + foundCasks).stableSorted { a, b in
            (FuzzyMatcher.score(query, in: a.name) ?? 0) > (FuzzyMatcher.score(query, in: b.name) ?? 0)
        }
    }

    static func item(_ package: Package, installed: Bool, outdated: Bool = false) -> ResultItem {
        let flag = package.isCask ? " --cask" : ""
        let homepage = URL(string: "https://formulae.brew.sh/\(package.isCask ? "cask" : "formula")/\(package.name)")!
        var actions: [ItemAction] = []
        if outdated {
            actions.append(ItemAction(title: "Upgrade", symbol: "arrow.up.circle") { Terminal.run("brew upgrade\(flag) \(package.name)", launcher: $0) })
        } else if !installed {
            actions.append(ItemAction(title: "Install", symbol: "arrow.down.circle") { Terminal.run("brew install\(flag) \(package.name)", launcher: $0) })
        }
        actions.append(ItemAction(title: "Show Info", symbol: "info.circle") { Terminal.run("brew info\(flag) \(package.name)", launcher: $0) })
        if installed {
            if !outdated {
                actions.append(ItemAction(title: "Upgrade", symbol: "arrow.up.circle") { Terminal.run("brew upgrade\(flag) \(package.name)", launcher: $0) })
            }
            actions.append(ItemAction(title: "Uninstall", symbol: "trash") { Terminal.run("brew uninstall\(flag) \(package.name)", launcher: $0) })
        }
        actions.append(.open(homepage, title: "Open on formulae.brew.sh"))
        actions.append(.copy("brew install\(flag) \(package.name)", title: "Copy Install Command"))

        let subtitle: String?
        if let newVersion = package.newVersion {
            subtitle = "\(package.version ?? "?") → \(newVersion)"
        } else {
            subtitle = package.version
        }
        return ResultItem(
            id: "brew:\(package.isCask ? "cask" : "formula"):\(package.name)", title: package.name, subtitle: subtitle,
            icon: .symbol(package.isCask ? "macwindow" : "terminal", .orange),
            accessory: installed ? (package.isCask ? "Cask · Installed" : "Installed") : (package.isCask ? "Cask" : "Formula"),
            recordsUsage: false, actions: actions
        )
    }
}

@MainActor
enum HomebrewCommands {
    static let all: [Command] = [
        Command(id: "brew-search", title: "Search Homebrew", symbol: "mug.fill", color: .orange,
                keywords: ["brew", "install", "package", "formula", "cask"], accessory: "Homebrew", feature: .homebrew) { launcher in
            var installedNames: Set<String>?
            launcher.push(RemoteListMode(title: "Search Homebrew", placeholder: "Search formulae and casks…", symbol: "mug",
                                         remoteSearch: true, setupTab: nil) { query in
                if installedNames == nil {
                    installedNames = Set(((try? await Brew.installed()) ?? []).map(\.name))
                }
                return try await Brew.search(query).prefix(60).map { Brew.item($0, installed: installedNames?.contains($0.name) ?? false) }
            })
        },
        Command(id: "brew-installed", title: "Installed Brew Packages", symbol: "mug.fill", color: .orange,
                keywords: ["brew", "list", "homebrew"], accessory: "Homebrew", feature: .homebrew) { launcher in
            launcher.push(RemoteListMode(title: "Installed Packages", placeholder: "Filter installed packages…", symbol: "mug", setupTab: nil) { _ in
                try await Brew.installed().map { Brew.item($0, installed: true) }
            })
        },
        Command(id: "brew-outdated", title: "Outdated Brew Packages", symbol: "arrow.up.circle.fill", color: .orange,
                keywords: ["brew", "upgrade", "updates", "homebrew"], accessory: "Homebrew", feature: .homebrew) { launcher in
            launcher.push(RemoteListMode(title: "Outdated Packages", placeholder: "Filter outdated packages…", symbol: "arrow.up.circle", setupTab: nil) { _ in
                let packages = try await Brew.outdated()
                guard !packages.isEmpty else { return [] }
                let upgradeAll = Terminal.item("brew upgrade", title: "Upgrade All (\(packages.count))", score: 0)
                return [upgradeAll] + packages.map { Brew.item($0, installed: true, outdated: true) }
            })
        },
        Command(id: "brew-upgrade-all", title: "Upgrade All Brew Packages", symbol: "arrow.triangle.2.circlepath", color: .orange,
                keywords: ["brew", "update", "homebrew"], accessory: "Homebrew", feature: .homebrew) { launcher in
            Terminal.run("brew update && brew upgrade", launcher: launcher)
        },
    ]
}
