import AppKit

struct GoogleTaskEntry: Decodable {
    let id: String
    let title: String?
    let notes: String?
    let status: String?
    let due: String?
    let deleted: Bool?
    let hidden: Bool?
    let webViewLink: String?
    var listTitle: String = ""
    var listID: String = ""

    private enum CodingKeys: String, CodingKey {
        case id, title, notes, status, due, deleted, hidden, webViewLink
    }

    // Google Tasks due dates have no time-of-day: interpret the date in the user's time zone.
    var dueDate: Date? { due.flatMap { GoogleDate.day($0) } }
    var isIncomplete: Bool { status != "completed" && deleted != true && hidden != true }

    @MainActor var item: ResultItem {
        let dueText = dueDate.map { "Due " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "No due date"
        let url = webViewLink.flatMap(URL.init(string:)) ?? URL(string: "https://tasks.google.com/")!
        return ResultItem(id: "google-task:\(listID):\(id)", title: title ?? "Untitled Task",
            subtitle: "\(dueText) · \(listTitle)", icon: .symbol("checkmark.circle", .blue), accessory: "Task",
            detail: ItemDetail(text: notes ?? "", metadata: [("List", listTitle), ("Due", dueText)]), recordsUsage: false,
            actions: [.open(url, title: "Open in Google Tasks"), .copy(title ?? "", title: "Copy Task")])
    }
}

@MainActor
enum GoogleTasks {
    struct TaskList: Decodable { let id: String; let title: String }
    private static var cache: (tasks: [GoogleTaskEntry], fetchedAt: Date, session: UUID)?
    private static var loading: (id: UUID, session: UUID, task: Task<[GoogleTaskEntry], Error>)?

    static func load(force: Bool = false) async throws -> [GoogleTaskEntry] {
        guard Feature.googleTasks.isOn else { return [] }
        let auth = GoogleAuth.shared
        guard auth.hasAccess(to: .tasks) else { throw APIError("Connect Google in Settings → Extensions to grant Tasks access") }
        let session = auth.sessionID
        if !force, let cache, cache.session == session, Date().timeIntervalSince(cache.fetchedAt) < 60 {
            return cache.tasks
        }
        if force || loading?.session != session {
            loading?.task.cancel()
            loading = nil
        }
        if loading == nil {
            loading = (UUID(), session, Task {
                let token = try await auth.token(for: .tasks)
                return try await fetch(token: token)
            })
        }
        let load = loading!
        do {
            let tasks = try await load.task.value
            guard session == auth.sessionID else { throw CancellationError() }
            if loading?.id == load.id {
                cache = (tasks, Date(), session)
                loading = nil
            }
            return tasks
        } catch {
            if loading?.id == load.id { loading = nil }
            throw error
        }
    }

    static func fetch(token: String, send: (URLRequest) async throws -> Data = HTTP.data) async throws -> [GoogleTaskEntry] {
        let base = URL(string: "https://tasks.googleapis.com/tasks/v1")!
        let lists = try await GoogleAPI.list(TaskList.self, url: base.appendingPathComponent("users/@me/lists"),
            token: token, query: [URLQueryItem(name: "maxResults", value: "1000")], send: send)
        var tasks: [GoogleTaskEntry] = []
        for list in lists {
            let entries = try await GoogleAPI.list(GoogleTaskEntry.self,
                url: base.appendingPathComponent("lists").appendingPathComponent(list.id).appendingPathComponent("tasks"),
                token: token, query: [URLQueryItem(name: "maxResults", value: "100"),
                                     URLQueryItem(name: "showCompleted", value: "false"),
                                     URLQueryItem(name: "showDeleted", value: "false"),
                                     URLQueryItem(name: "showHidden", value: "false"),
                                     URLQueryItem(name: "showAssigned", value: "true")], send: send)
            tasks += entries.filter(\.isIncomplete).map { entry in
                var entry = entry
                entry.listTitle = list.title
                entry.listID = list.id
                return entry
            }
        }
        return tasks.stableSorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
    }
}

@MainActor
enum GoogleTasksCommands {
    static let all: [Command] = [
        Command(id: "google-tasks", title: "My Google Tasks", symbol: "checklist", color: .blue,
                keywords: ["todo", "to-do", "tasks", "due"], accessory: "Google Tasks", feature: .googleTasks) { launcher in
            launcher.push(RemoteListMode(title: "My Google Tasks", symbol: "checklist", showsDetail: true) { _ in
                try await GoogleTasks.load(force: true).map(\.item)
            })
        },
    ]
}
