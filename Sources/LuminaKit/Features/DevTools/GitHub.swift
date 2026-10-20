import Foundation

/// GitHub through the `gh` CLI, so it reuses your existing `gh auth login`.
@MainActor
enum GitHub {
    static var ghPath: String? { Shell.findExecutable("gh") }

    static func gh(_ arguments: [String]) async throws -> Data {
        guard let ghPath else { throw APIError("GitHub CLI not found — run “brew install gh”, then “gh auth login”") }
        do {
            return Data(try await Shell.tool(ghPath, arguments).utf8)
        } catch let error as APIError where error.message.contains("auth login") {
            throw APIError("Not signed in to GitHub — run “gh auth login” (Settings → Extensions)")
        }
    }

    struct Issue: Decodable {
        struct Repository: Decodable { let nameWithOwner: String }
        let number: Int
        let title: String
        let url: String
        let repository: Repository
        let updatedAt: Date?
        let isDraft: Bool?
    }

    struct Repo: Decodable {
        let fullName: String?
        let nameWithOwner: String?
        let description: String?
        let url: String
        let stargazersCount: Int?
        var name: String { fullName ?? nameWithOwner ?? url }
    }

    static func pullRequests(_ filter: String) async throws -> [ResultItem] {
        let data = try await gh(["search", "prs", filter, "--state=open", "--limit=50", "--sort=updated",
                                 "--json", "number,title,url,repository,updatedAt,isDraft"])
        return try HTTP.decode([Issue].self, from: data).map { item(for: $0, pullRequest: true) }
    }

    static func issues() async throws -> [ResultItem] {
        let data = try await gh(["search", "issues", "--assignee=@me", "--state=open", "--limit=50", "--sort=updated",
                                 "--json", "number,title,url,repository,updatedAt"])
        return try HTTP.decode([Issue].self, from: data).map { item(for: $0, pullRequest: false) }
    }

    static func myRepositories() async throws -> [ResultItem] {
        let data = try await gh(["repo", "list", "--limit=200", "--json", "nameWithOwner,description,url"])
        return try HTTP.decode([Repo].self, from: data).map(item(for:))
    }

    static func searchRepositories(_ query: String) async throws -> [ResultItem] {
        let data = try await gh(["search", "repos", query, "--limit=30", "--json", "fullName,description,url,stargazersCount"])
        return try HTTP.decode([Repo].self, from: data).map(item(for:))
    }

    private static func item(for issue: Issue, pullRequest: Bool) -> ResultItem {
        let url = URL(string: issue.url)!
        let symbol = pullRequest ? "arrow.triangle.pull" : "smallcircle.filled.circle"
        return ResultItem(
            id: "gh:" + issue.url, title: issue.title, subtitle: "\(issue.repository.nameWithOwner) #\(issue.number)",
            icon: .symbol(symbol, issue.isDraft == true ? .gray : (pullRequest ? .purple : .green)),
            accessory: [issue.isDraft == true ? "Draft" : nil, issue.updatedAt?.shortRelative].compactMap { $0 }.joined(separator: " · "),
            keywords: [issue.repository.nameWithOwner, "#\(issue.number)"], recordsUsage: false,
            actions: [.open(url, title: "Open in Browser"), .copy(issue.url, title: "Copy URL"),
                      .copy("\(issue.repository.nameWithOwner)#\(issue.number)", title: "Copy Reference")]
        )
    }

    private static func item(for repo: Repo) -> ResultItem {
        let url = URL(string: repo.url)!
        return ResultItem(
            id: "gh:" + repo.url, title: repo.name, subtitle: repo.description,
            icon: .symbol("book.closed.fill", .black), accessory: repo.stargazersCount.map { "★ \($0)" },
            recordsUsage: false,
            actions: [
                .open(url, title: "Open in Browser"),
                .copy(repo.url + ".git", title: "Copy Clone URL"),
                ItemAction(title: "Clone to ~/Developer", symbol: "arrow.down.doc") { launcher in
                    Terminal.run("mkdir -p ~/Developer && cd ~/Developer && gh repo clone \(repo.name)", launcher: launcher)
                },
                .open(url.appendingPathComponent("pulls"), title: "Open Pull Requests"),
                .open(url.appendingPathComponent("issues"), title: "Open Issues"),
            ]
        )
    }
}

@MainActor
enum GitHubCommands {
    private static func command(_ id: String, _ title: String, symbol: String, keywords: [String],
                                makeMode: @escaping @MainActor () -> LauncherMode) -> Command {
        Command(id: id, title: title, symbol: symbol, color: .black, keywords: ["github", "gh"] + keywords,
                accessory: "GitHub", feature: .github) { $0.push(makeMode()) }
    }

    static let all: [Command] = [
        command("github-my-prs", "My Pull Requests", symbol: "arrow.triangle.pull", keywords: ["pr", "pull requests"]) {
            RemoteListMode(title: "My Pull Requests", symbol: "arrow.triangle.pull") { _ in try await GitHub.pullRequests("--author=@me") }
        },
        command("github-review-requests", "Review Requests", symbol: "eye.fill", keywords: ["pr", "review", "pull requests"]) {
            RemoteListMode(title: "Review Requests", symbol: "eye") { _ in try await GitHub.pullRequests("--review-requested=@me") }
        },
        command("github-my-issues", "My GitHub Issues", symbol: "smallcircle.filled.circle", keywords: ["issues", "assigned"]) {
            RemoteListMode(title: "My GitHub Issues", symbol: "smallcircle.filled.circle") { _ in try await GitHub.issues() }
        },
        command("github-my-repos", "My GitHub Repositories", symbol: "book.closed.fill", keywords: ["repos", "repositories"]) {
            RemoteListMode(title: "My Repositories", symbol: "book.closed") { _ in try await GitHub.myRepositories() }
        },
        command("github-search-repos", "Search GitHub Repositories", symbol: "magnifyingglass", keywords: ["repos", "repositories"]) {
            RemoteListMode(title: "Search Repositories", placeholder: "Search GitHub…", symbol: "magnifyingglass", remoteSearch: true) {
                try await GitHub.searchRepositories($0)
            }
        },
    ]
}
