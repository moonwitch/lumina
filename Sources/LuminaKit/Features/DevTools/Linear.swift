import AppKit
import SwiftUI

@MainActor
enum Linear {
    struct Issue: Decodable {
        struct State: Decodable { let name: String; let color: String?; let type: String? }
        struct Team: Decodable { let key: String }
        let identifier: String
        let title: String
        let url: String
        let branchName: String?
        let priority: Int?
        let state: State?
        let team: Team?
    }

    struct Team: Decodable {
        let id: String
        let key: String
        let name: String
    }

    private struct GraphQLResponse<T: Decodable>: Decodable {
        struct GraphQLError: Decodable { let message: String }
        let data: T?
        let errors: [GraphQLError]?
    }

    private static let issueFields = "identifier title url branchName priority state { name color type } team { key }"

    static var isConfigured: Bool { Keychain.has(.linearAPIKey) }

    static func query<T: Decodable>(_ query: String, variables: [String: Any] = [:], as type: T.Type) async throws -> T {
        guard let key = Keychain.get(.linearAPIKey) else { throw APIError("Add a Linear API key in Settings → Extensions") }
        let request = HTTP.request(URL(string: "https://api.linear.app/graphql")!, method: "POST",
                                   headers: ["Authorization": key], json: ["query": query, "variables": variables])
        let response = try await HTTP.json(GraphQLResponse<T>.self, request)
        if let error = response.errors?.first { throw APIError("Linear: \(error.message)") }
        guard let data = response.data else { throw APIError("Linear returned no data") }
        return data
    }

    static func myIssues() async throws -> [ResultItem] {
        struct Payload: Decodable { struct Viewer: Decodable { struct Issues: Decodable { let nodes: [Issue] }; let assignedIssues: Issues }; let viewer: Viewer }
        let data = try await query("""
        query { viewer { assignedIssues(first: 100, orderBy: updatedAt, filter: { state: { type: { nin: ["completed", "canceled"] } } }) { nodes { \(issueFields) } } } }
        """, as: Payload.self)
        return data.viewer.assignedIssues.nodes.map(item(for:))
    }

    static func search(_ term: String) async throws -> [ResultItem] {
        struct Payload: Decodable { struct Results: Decodable { let nodes: [Issue] }; let searchIssues: Results }
        let data = try await query("query($term: String!) { searchIssues(term: $term, first: 30) { nodes { \(issueFields) } } }",
                                   variables: ["term": term], as: Payload.self)
        return data.searchIssues.nodes.map(item(for:))
    }

    static func issue(identifier: String) async throws -> ResultItem? {
        struct Payload: Decodable { let issue: Issue? }
        let data = try await query("query($id: String!) { issue(id: $id) { \(issueFields) } }", variables: ["id": identifier], as: Payload.self)
        return data.issue.map(item(for:))
    }

    static func teams() async throws -> (viewerID: String, teams: [Team]) {
        struct Payload: Decodable {
            struct Viewer: Decodable { let id: String }
            struct Teams: Decodable { let nodes: [Team] }
            let viewer: Viewer
            let teams: Teams
        }
        let data = try await query("query { viewer { id } teams { nodes { id key name } } }", as: Payload.self)
        return (data.viewer.id, data.teams.nodes)
    }

    static func createIssue(title: String, teamID: String, assigneeID: String) async throws -> (identifier: String, url: String) {
        struct Payload: Decodable {
            struct Payload: Decodable { struct Created: Decodable { let identifier: String; let url: String }; let issue: Created? }
            let issueCreate: Payload
        }
        let data = try await query("""
        mutation($input: IssueCreateInput!) { issueCreate(input: $input) { success issue { identifier url } } }
        """, variables: ["input": ["title": title, "teamId": teamID, "assigneeId": assigneeID]], as: Payload.self)
        guard let issue = data.issueCreate.issue else { throw APIError("Linear didn't create the issue") }
        return (issue.identifier, issue.url)
    }

    static func item(for issue: Issue) -> ResultItem {
        let url = URL(string: issue.url)!
        let priority = ["", "Urgent", "High", "Medium", "Low"]
        let priorityText = issue.priority.flatMap { $0 > 0 && $0 < priority.count ? priority[$0] : nil }
        var actions: [ItemAction] = [.open(url, title: "Open in Linear"), .copy(issue.identifier, title: "Copy ID"), .copy(issue.url, title: "Copy URL")]
        if let branch = issue.branchName { actions.append(.copy(branch, title: "Copy Git Branch Name")) }
        return ResultItem(
            id: "linear:" + issue.identifier, title: issue.title,
            subtitle: [issue.identifier, issue.state?.name].compactMap { $0 }.joined(separator: " · "),
            icon: .symbol(issue.state?.type == "started" ? "circle.lefthalf.filled" : "circle", Color(hex: issue.state?.color) ?? .indigo),
            accessory: priorityText, keywords: [issue.identifier], recordsUsage: false, actions: actions
        )
    }
}


@MainActor
enum LinearCommands {
    static let all: [Command] = [
        Command(id: "linear-my-issues", title: "My Linear Issues", symbol: "checklist", color: .indigo,
                keywords: ["linear", "issues", "tickets", "assigned"], accessory: "Linear", feature: .linear) { launcher in
            launcher.push(RemoteListMode(title: "My Linear Issues", symbol: "checklist") { _ in try await Linear.myIssues() })
        },
        Command(id: "linear-search", title: "Search Linear Issues", symbol: "magnifyingglass", color: .indigo,
                keywords: ["linear", "issues", "find"], accessory: "Linear", feature: .linear) { launcher in
            launcher.push(RemoteListMode(title: "Search Linear", placeholder: "Search issues…", symbol: "magnifyingglass", remoteSearch: true) {
                try await Linear.search($0)
            })
        },
        Command(id: "linear-create", title: "Create Linear Issue", symbol: "plus.circle.fill", color: .indigo,
                keywords: ["linear", "new issue", "ticket"], accessory: "Linear", feature: .linear) { launcher in
            launcher.push(ArgumentMode(title: "Create Linear Issue", placeholder: "Issue title", symbol: "plus.circle", actionTitle: "Create") { title, launcher in
                launcher.push(RemoteListMode(title: "Choose Team", placeholder: "Filter teams…", symbol: "person.3") { _ in
                    let (viewerID, teams) = try await Linear.teams()
                    return teams.map { team in
                        ResultItem(id: "linear-team:" + team.id, title: team.name, subtitle: team.key, icon: .symbol("person.3.fill", .indigo),
                                   recordsUsage: false, actions: [ItemAction(title: "Create in \(team.key)", symbol: "plus") { launcher in
                                       launcher.hide()
                                       Task {
                                           do {
                                               let created = try await Linear.createIssue(title: title, teamID: team.id, assigneeID: viewerID)
                                               Pasteboard.copy(created.url)
                                               HUD.shared.show("Created \(created.identifier) — link copied")
                                           } catch {
                                               HUD.shared.show(error.localizedDescription, symbol: "xmark.octagon.fill")
                                           }
                                       }
                                   }])
                    }
                })
            })
        },
    ]
}
