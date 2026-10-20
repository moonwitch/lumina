import AppKit
import SwiftUI

@MainActor
enum Jira {
    struct Issue: Decodable {
        struct Fields: Decodable {
            struct Status: Decodable {
                struct Category: Decodable { let key: String? }
                let name: String
                let statusCategory: Category?
            }
            struct Named: Decodable { let name: String }
            let summary: String?
            let status: Status?
            let issuetype: Named?
            let priority: Named?
        }
        let key: String
        let fields: Fields
    }

    static var site: String {
        Settings.shared.data.jiraSite
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    }

    static var isConfigured: Bool {
        !site.isEmpty && !Settings.shared.data.jiraEmail.isEmpty && Keychain.has(.jiraToken)
    }

    static func get(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
        guard isConfigured, let token = Keychain.get(.jiraToken) else {
            throw APIError("Add your Jira site, email and API token in Settings → Extensions")
        }
        var components = URLComponents(string: "https://\(site)\(path)")!
        if !query.isEmpty { components.queryItems = query }
        let credentials = Data("\(Settings.shared.data.jiraEmail):\(token)".utf8).base64EncodedString()
        let request = HTTP.request(components.url!, headers: ["Authorization": "Basic \(credentials)", "Accept": "application/json"])
        return try await HTTP.data(request)
    }

    static func search(jql: String) async throws -> [ResultItem] {
        struct Response: Decodable { let issues: [Issue] }
        let data = try await get("/rest/api/3/search/jql", query: [
            URLQueryItem(name: "jql", value: jql),
            URLQueryItem(name: "fields", value: "summary,status,issuetype,priority"),
            URLQueryItem(name: "maxResults", value: "50"),
        ])
        return try HTTP.decode(Response.self, from: data).issues.map(item(for:))
    }

    static func myIssues() async throws -> [ResultItem] {
        try await search(jql: "assignee = currentUser() AND statusCategory != Done ORDER BY updated DESC")
    }

    static func search(text: String) async throws -> [ResultItem] {
        if isKey(text) { return try await search(jql: "key = \"\(text.uppercased())\"") }
        let escaped = text.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "\"", with: "")
        return try await search(jql: "text ~ \"\(escaped)*\" ORDER BY updated DESC")
    }

    static func issue(key: String) async throws -> ResultItem? {
        let data = try await get("/rest/api/3/issue/\(key.uppercased())", query: [URLQueryItem(name: "fields", value: "summary,status,issuetype,priority")])
        return item(for: try HTTP.decode(Issue.self, from: data))
    }

    static func isKey(_ text: String) -> Bool {
        text.firstMatch(#"^[A-Za-z][A-Za-z0-9]{1,9}-\d+$"#) != nil
    }

    static func item(for issue: Issue) -> ResultItem {
        let url = URL(string: "https://\(site)/browse/\(issue.key)")!
        let color: Color
        switch issue.fields.status?.statusCategory?.key {
        case "done": color = .green
        case "indeterminate": color = .blue
        default: color = .gray
        }
        return ResultItem(
            id: "jira:" + issue.key, title: issue.fields.summary ?? issue.key,
            subtitle: [issue.key, issue.fields.status?.name].compactMap { $0 }.joined(separator: " · "),
            icon: .symbol("square.stack.3d.up.fill", color),
            accessory: issue.fields.issuetype?.name, keywords: [issue.key], recordsUsage: false,
            actions: [.open(url, title: "Open in Jira"), .copy(issue.key, title: "Copy Key"), .copy(url.absoluteString, title: "Copy URL")]
        )
    }
}

/// Typing an issue key like `ENG-123` looks it up in Jira and Linear.
@MainActor
final class IssueKeyProvider: ResultProvider {
    let isSlow = true

    func search(_ query: String) async -> [ResultItem] {
        let key = query.trimmingCharacters(in: .whitespaces)
        guard Jira.isKey(key) else { return [] }
        var results: [ResultItem] = []
        if Feature.jira.isOn, Jira.isConfigured, let item = try? await Jira.issue(key: key) {
            results.append(item)
        }
        if Feature.linear.isOn, Linear.isConfigured, let item = try? await Linear.issue(identifier: key.uppercased()) {
            results.append(item)
        }
        return results.map { var item = $0; item.score = 6; return item }
    }
}

@MainActor
enum JiraCommands {
    static let all: [Command] = [
        Command(id: "jira-my-issues", title: "My Jira Issues", symbol: "square.stack.3d.up.fill", color: .blue,
                keywords: ["jira", "issues", "tickets", "assigned"], accessory: "Jira", feature: .jira) { launcher in
            launcher.push(RemoteListMode(title: "My Jira Issues", symbol: "square.stack.3d.up") { _ in try await Jira.myIssues() })
        },
        Command(id: "jira-search", title: "Search Jira Issues", symbol: "magnifyingglass", color: .blue,
                keywords: ["jira", "find", "tickets"], accessory: "Jira", feature: .jira) { launcher in
            launcher.push(RemoteListMode(title: "Search Jira", placeholder: "Search text or an issue key…", symbol: "magnifyingglass", remoteSearch: true) {
                try await Jira.search(text: $0)
            })
        },
        Command(id: "jira-create", title: "Create Jira Issue", symbol: "plus.circle.fill", color: .blue,
                keywords: ["jira", "new ticket"], accessory: "Jira", feature: .jira) { launcher in
            launcher.hide()
            guard !Jira.site.isEmpty, let url = URL(string: "https://\(Jira.site)/secure/CreateIssue!default.jspa") else {
                SettingsWindowController.shared.show(tab: .extensions)
                return
            }
            NSWorkspace.shared.open(url)
        },
    ]
}
