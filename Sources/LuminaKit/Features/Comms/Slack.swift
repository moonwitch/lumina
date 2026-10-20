import AppKit

@MainActor
enum Slack {
    static var isConfigured: Bool { Keychain.has(.slackToken) }
    private static var teamID: String?

    struct Conversation: Decodable {
        let id: String
        let name: String?
        let is_im: Bool?
        let is_mpim: Bool?
        let is_private: Bool?
        let user: String?
    }

    struct User: Decodable {
        struct Profile: Decodable { let display_name: String?; let real_name: String? }
        let id: String
        let name: String
        let deleted: Bool?
        let is_bot: Bool?
        let profile: Profile?
        var displayName: String {
            [profile?.display_name, profile?.real_name].compactMap { $0 }.first { !$0.isEmpty } ?? name
        }
    }

    private struct Envelope: Decodable {
        struct Metadata: Decodable { let next_cursor: String? }
        let ok: Bool
        let error: String?
        let response_metadata: Metadata?
    }

    static func call<T: Decodable>(_ method: String, params: [String: String] = [:], body: [String: Any]? = nil, as type: T.Type) async throws -> T {
        guard let token = Keychain.get(.slackToken) else { throw APIError("Add a Slack user token in Settings → Extensions") }
        var components = URLComponents(string: "https://slack.com/api/\(method)")!
        if body == nil, !params.isEmpty { components.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) } }
        let request = HTTP.request(components.url!, method: body == nil ? "GET" : "POST",
                                   headers: ["Authorization": "Bearer \(token)"], json: body)
        let data = try await HTTP.data(request)
        let envelope = try HTTP.decode(Envelope.self, from: data)
        guard envelope.ok else {
            let error = envelope.error ?? "unknown_error"
            throw APIError(error == "missing_scope" ? "Slack token is missing a scope (see Settings → Extensions)" : "Slack: \(error)")
        }
        return try HTTP.decode(type, from: data)
    }

    /// Follows Slack's cursor pagination up to `pages` pages, collecting the array under `key`.
    static func paged<T: Decodable>(_ method: String, key: String, params: [String: String], pages: Int = 6, as: T.Type) async throws -> [T] {
        guard let token = Keychain.get(.slackToken) else { throw APIError("Add a Slack user token in Settings → Extensions") }
        var results: [T] = []
        var cursor: String?
        for _ in 0..<pages {
            var query = params
            if let cursor, !cursor.isEmpty { query["cursor"] = cursor }
            var components = URLComponents(string: "https://slack.com/api/\(method)")!
            components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            let data = try await HTTP.data(HTTP.request(components.url!, headers: ["Authorization": "Bearer \(token)"]))
            let envelope = try HTTP.decode(Envelope.self, from: data)
            guard envelope.ok else { throw APIError("Slack: \(envelope.error ?? "unknown_error")") }
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            results += try HTTP.decode([T].self, from: JSONSerialization.data(withJSONObject: object?[key] ?? []))
            cursor = envelope.response_metadata?.next_cursor
            if cursor?.isEmpty ?? true { break }
        }
        return results
    }

    static func team() async throws -> String {
        if let teamID { return teamID }
        struct Auth: Decodable { let team_id: String }
        let id = try await call("auth.test", as: Auth.self).team_id
        teamID = id
        return id
    }

    static func channels() async throws -> [ResultItem] {
        async let team = team()
        async let conversations = paged("conversations.list", key: "channels",
                                        params: ["types": "public_channel,private_channel,mpim,im", "exclude_archived": "true", "limit": "1000"],
                                        as: Conversation.self)
        async let users = paged("users.list", key: "members", params: ["limit": "1000"], as: User.self)
        let teamID = try await team
        let names = Dictionary(try await users.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        return try await conversations.compactMap { conversation -> ResultItem? in
            let title: String
            let symbol: String
            if conversation.is_im == true {
                guard let user = conversation.user.flatMap({ names[$0] }), user.deleted != true, user.is_bot != true else { return nil }
                title = user.displayName
                symbol = "person.fill"
            } else if conversation.is_mpim == true {
                title = (conversation.name ?? "group").replacingOccurrences(of: "mpdm-", with: "").replacingOccurrences(of: "--", with: ", ")
                symbol = "person.2.fill"
            } else {
                title = "#" + (conversation.name ?? conversation.id)
                symbol = conversation.is_private == true ? "lock.fill" : "number"
            }
            let deepLink = URL(string: "slack://channel?team=\(teamID)&id=\(conversation.id)")!
            return ResultItem(
                id: "slack:" + conversation.id, title: title, icon: .symbol(symbol, .purple),
                accessory: conversation.is_im == true ? "DM" : nil,
                actions: [.open(deepLink, title: "Open in Slack"), .copy(deepLink.absoluteString, title: "Copy Deep Link")]
            )
        }
    }

    static func setStatus(text: String, emoji: String, until expiration: Date?) async throws {
        struct Response: Decodable { let ok: Bool }
        _ = try await call("users.profile.set", body: ["profile": [
            "status_text": text, "status_emoji": emoji,
            "status_expiration": expiration.map { Int($0.timeIntervalSince1970) } ?? 0,
        ]], as: Response.self)
    }
}

@MainActor
final class SlackStatusMode: LauncherMode {
    let title = "Set Slack Status"
    let placeholder = "Pick a preset or type a custom status"
    let symbol = "bubble.left.fill"

    private let presets: [(String, String, String, Int?)] = [
        ("In a meeting", ":calendar:", "📅", 60),
        ("Focusing", ":dart:", "🎯", 120),
        ("Lunch", ":hamburger:", "🍔", 60),
        ("Commuting", ":bus:", "🚌", 30),
        ("Working remotely", ":house_with_garden:", "🏡", nil),
        ("Out sick", ":face_with_thermometer:", "🤒", nil),
        ("On holiday", ":palm_tree:", "🌴", nil),
    ]

    func items(for query: String) async -> [ResultItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        var items: [ResultItem] = []
        if !q.isEmpty {
            items.append(statusItem(text: q, emoji: ":speech_balloon:", display: "💬", minutes: nil, score: 10))
        }
        items += presets.map { statusItem(text: $0.0, emoji: $0.1, display: $0.2, minutes: $0.3, score: 0) }
        items.append(ResultItem(id: "slack-status:clear", title: "Clear Status", icon: .symbol("xmark.circle", .gray), recordsUsage: false,
                                actions: [ItemAction(title: "Clear Status", symbol: "xmark") { launcher in
                                    launcher.hide()
                                    Self.apply(text: "", emoji: "", until: nil, message: "Slack status cleared")
                                }]))
        return q.isEmpty ? items : [items[0]] + filterItems(Array(items.dropFirst()), q)
    }

    private func statusItem(text: String, emoji: String, display: String, minutes: Int?, score: Double) -> ResultItem {
        let durations: [(String, Int?)] = [("1 hour", 60), ("30 minutes", 30), ("4 hours", 240), ("Today", Self.minutesUntilEndOfDay), ("Don't clear", nil)]
        let defaultTitle = minutes.map { $0 >= 60 ? "\($0 / 60) hour\($0 >= 120 ? "s" : "")" : "\($0) minutes" } ?? "until cleared"
        var actions = [ItemAction(title: "Set for \(defaultTitle)", symbol: "checkmark") { launcher in
            launcher.hide()
            Self.apply(text: text, emoji: emoji, until: minutes.map { Date().addingTimeInterval(Double($0) * 60) }, message: "Slack status set")
        }]
        actions += durations.map { name, duration in
            ItemAction(title: "Set for \(name)", symbol: "clock") { launcher in
                launcher.hide()
                Self.apply(text: text, emoji: emoji, until: duration.map { Date().addingTimeInterval(Double($0) * 60) }, message: "Slack status set")
            }
        }
        return ResultItem(id: "slack-status:" + text, title: text, subtitle: minutes == nil ? nil : "Clears after \(defaultTitle)",
                          icon: .emoji(display), score: score, recordsUsage: false, actions: actions)
    }

    private static var minutesUntilEndOfDay: Int {
        let end = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: Date()) ?? Date()
        return max(1, Int(end.timeIntervalSinceNow / 60))
    }

    static func apply(text: String, emoji: String, until: Date?, message: String) {
        Task {
            do {
                try await Slack.setStatus(text: text, emoji: emoji, until: until)
                HUD.shared.show(message, symbol: "bubble.left.fill")
            } catch {
                HUD.shared.show(error.localizedDescription, symbol: "xmark.octagon.fill")
            }
        }
    }
}

@MainActor
enum SlackCommands {
    static let all: [Command] = [
        Command(id: "slack-channels", title: "Open Slack Channel", symbol: "number", color: .purple,
                keywords: ["slack", "channel", "dm", "message"], accessory: "Slack", feature: .slack) { launcher in
            launcher.push(RemoteListMode(title: "Slack Channels", placeholder: "Search channels and people…", symbol: "number") { _ in
                try await Slack.channels()
            })
        },
        Command(id: "slack-status", title: "Set Slack Status", symbol: "bubble.left.fill", color: .purple,
                keywords: ["slack", "status", "away"], accessory: "Slack", feature: .slack) { $0.push(SlackStatusMode()) },
    ]
}
