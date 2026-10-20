import AppKit
import CryptoKit
import Network

/// Google OAuth for a desktop app: browser sign-in, loopback redirect, PKCE.
/// You supply your own OAuth client (Google Cloud → Credentials → Desktop app).
@MainActor
final class GoogleAuth {
    static let shared = GoogleAuth()

    private var accessToken: (value: String, expires: Date)?
    private let scope = "https://www.googleapis.com/auth/gmail.readonly"

    var isSignedIn: Bool { Keychain.has(.googleRefreshToken) }

    private struct TokenResponse: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
    }

    func token() async throws -> String {
        if let accessToken, accessToken.expires > Date().addingTimeInterval(60) { return accessToken.value }
        guard let refresh = Keychain.get(.googleRefreshToken) else { throw APIError("Sign in to Google in Settings → Extensions") }
        let response = try await exchange(["grant_type": "refresh_token", "refresh_token": refresh])
        return response.access_token
    }

    func signIn() async throws {
        let clientID = Settings.shared.data.googleClientID.trimmingCharacters(in: .whitespaces)
        guard !clientID.isEmpty, Keychain.has(.googleClientSecret) else { throw APIError("Enter your Google OAuth client ID and secret first") }

        let verifier = Self.randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
        let state = Self.randomString(24)
        let server = LoopbackServer()
        let port = try await server.start()
        let redirect = "http://127.0.0.1:\(port)"

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state),
        ]
        NSWorkspace.shared.open(components.url!)

        let params = try await server.waitForCallback()
        if let error = params["error"] { throw APIError("Google sign-in failed: \(error)") }
        guard params["state"] == state, let code = params["code"] else { throw APIError("Google sign-in was interrupted") }
        let response = try await exchange(["grant_type": "authorization_code", "code": code,
                                           "redirect_uri": redirect, "code_verifier": verifier])
        guard let refresh = response.refresh_token else { throw APIError("Google didn't return a refresh token") }
        Keychain.set(refresh, for: .googleRefreshToken)
        NSApp.activate()
    }

    func signOut() {
        Keychain.set(nil, for: .googleRefreshToken)
        accessToken = nil
    }

    private func exchange(_ fields: [String: String]) async throws -> TokenResponse {
        var form = fields
        form["client_id"] = Settings.shared.data.googleClientID.trimmingCharacters(in: .whitespaces)
        form["client_secret"] = Keychain.get(.googleClientSecret) ?? ""
        let request = HTTP.request(URL(string: "https://oauth2.googleapis.com/token")!, method: "POST", form: form)
        let response = try await HTTP.json(TokenResponse.self, request)
        accessToken = (response.access_token, Date().addingTimeInterval(Double(response.expires_in)))
        return response
    }

    private static func randomString(_ length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<length).map { _ in chars.randomElement()! })
    }
}

/// One-shot HTTP listener on 127.0.0.1 that captures the OAuth redirect.
final class LoopbackServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "lumina.oauth")
    private var callback: CheckedContinuation<[String: String], Error>?

    init() {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try! NWListener(using: parameters)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            var resumed = false
            listener.stateUpdateHandler = { [listener] state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case let .failed(error):
                    resumed = true
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
            listener.start(queue: queue)
        }
    }

    func waitForCallback() async throws -> [String: String] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.callback = continuation
                self.queue.asyncAfter(deadline: .now() + 300) { self.finish(.failure(APIError("Google sign-in timed out"))) }
            }
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            let request = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let target = request.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            let items = URLComponents(string: "http://localhost" + target)?.queryItems ?? []
            let params = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
            let isCallback = params["code"] != nil || params["error"] != nil
            let body = isCallback
                ? "<html><body style='font-family:-apple-system;padding:40px'><h2>Lumina is connected to Google.</h2><p>You can close this tab.</p></body></html>"
                : "Not found"
            let response = "HTTP/1.1 \(isCallback ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            if isCallback { self?.finish(.success(params)) }
        }
    }

    private func finish(_ result: Result<[String: String], Error>) {
        guard let callback else { return }
        self.callback = nil
        listener.cancel()
        callback.resume(with: result)
    }
}

@MainActor
enum Gmail {
    private struct ListResponse: Decodable {
        struct Ref: Decodable { let id: String }
        let messages: [Ref]?
    }

    private struct Message: Decodable {
        struct Payload: Decodable {
            struct Header: Decodable { let name: String; let value: String }
            let headers: [Header]?
        }
        let id: String
        let threadId: String
        let snippet: String?
        let labelIds: [String]?
        let payload: Payload?
        let internalDate: String?

        func header(_ name: String) -> String? {
            payload?.headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
    }

    static func messages(query: String, limit: Int = 25) async throws -> [ResultItem] {
        let token = try await GoogleAuth.shared.token()
        let headers = ["Authorization": "Bearer \(token)"]
        var components = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages")!
        components.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "maxResults", value: "\(limit)")]
        let refs = try await HTTP.json(ListResponse.self, HTTP.request(components.url!, headers: headers)).messages ?? []

        let messages = try await withThrowingTaskGroup(of: (Int, Message).self) { group in
            for (index, ref) in refs.enumerated() {
                var detail = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages/\(ref.id)")!
                detail.queryItems = [URLQueryItem(name: "format", value: "metadata")]
                    + ["Subject", "From", "Date"].map { URLQueryItem(name: "metadataHeaders", value: $0) }
                let request = HTTP.request(detail.url!, headers: headers)
                group.addTask { (index, try await HTTP.json(Message.self, request)) }
            }
            var found: [(Int, Message)] = []
            for try await result in group { found.append(result) }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
        return messages.map(item(for:))
    }

    private static func item(for message: Message) -> ResultItem {
        let url = URL(string: "https://mail.google.com/mail/u/0/#all/\(message.threadId)")!
        let from = message.header("From").map(senderName) ?? "Unknown sender"
        let date = message.internalDate.flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) }
        let unread = message.labelIds?.contains("UNREAD") ?? false
        let subject = message.header("Subject").flatMap { $0.isEmpty ? nil : $0 } ?? "(no subject)"
        let snippet = decodeEntities(message.snippet ?? "")
        return ResultItem(
            id: "gmail:" + message.id, title: subject, subtitle: from,
            icon: .symbol(unread ? "envelope.badge.fill" : "envelope.open", unread ? .red : .gray),
            accessory: date?.shortRelative,
            detail: ItemDetail(text: snippet, metadata: [("From", message.header("From") ?? ""),
                                                        ("Date", date?.formatted(date: .abbreviated, time: .shortened) ?? "")]),
            recordsUsage: false,
            actions: [.open(url, title: "Open in Gmail"), .copy(subject, title: "Copy Subject")]
        )
    }

    private static func senderName(_ header: String) -> String {
        if let name = header.firstMatch(#"^\s*"?([^"<]+?)"?\s*<"#)?[1] { return name }
        return header
    }

    private static func decodeEntities(_ text: String) -> String {
        [("&#39;", "'"), ("&quot;", "\""), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }
}

@MainActor
enum GmailCommands {
    static let all: [Command] = [
        Command(id: "gmail-unread", title: "Unread Mail", symbol: "envelope.badge.fill", color: .red,
                keywords: ["gmail", "email", "inbox", "mail"], accessory: "Gmail", feature: .gmail) { launcher in
            launcher.push(RemoteListMode(title: "Unread Mail", symbol: "envelope.badge", showsDetail: true) { _ in
                try await Gmail.messages(query: "is:unread in:inbox")
            })
        },
        Command(id: "gmail-search", title: "Search Gmail", symbol: "magnifyingglass", color: .red,
                keywords: ["gmail", "email", "mail", "find"], accessory: "Gmail", feature: .gmail) { launcher in
            launcher.push(RemoteListMode(title: "Search Gmail", placeholder: "Gmail search, e.g. from:anna invoice", symbol: "envelope",
                                         showsDetail: true, remoteSearch: true) { try await Gmail.messages(query: $0) })
        },
    ]
}

@MainActor
enum MeetingCommands {
    static let all: [Command] = [
        Command(id: "new-google-meet", title: "New Google Meet", symbol: "video.fill", color: .green,
                keywords: ["meet", "call", "video"], accessory: "Meetings", feature: .meetings) { launcher in
            launcher.hide()
            NSWorkspace.shared.open(URL(string: "https://meet.google.com/new")!)
        },
        Command(id: "new-zoom", title: "New Zoom Meeting", symbol: "video.fill", color: .blue,
                keywords: ["zoom", "call", "video"], accessory: "Meetings", feature: .meetings) { launcher in
            launcher.hide()
            NSWorkspace.shared.open(URL(string: "https://zoom.us/start/videomeeting")!)
        },
        Command(id: "join-next-meeting", title: "Join Next Meeting", symbol: "video.badge.checkmark", color: .green,
                keywords: ["meeting", "call", "join", "zoom", "meet", "teams"], accessory: "Meetings", feature: .meetings) { launcher in
            launcher.hide()
            let service = CalendarService.shared
            guard service.isAuthorized else {
                Task { _ = await service.requestAccess() }
                HUD.shared.show("Allow calendar access to find your meetings", symbol: "calendar")
                return
            }
            let now = Date()
            let next = service.events(days: 2)
                .filter { $0.endDate > now && $0.startDate < now.addingTimeInterval(12 * 3600) }
                .compactMap { event in CalendarService.meetingURL(for: event).map { (event, $0) } }
                .first
            guard let (event, url) = next else {
                HUD.shared.show("No upcoming meeting with a video link", symbol: "video.slash")
                return
            }
            NSWorkspace.shared.open(url)
            HUD.shared.show("Joining \(event.title ?? "meeting")", symbol: "video.fill")
        },
    ]
}

private extension Data {
    var base64URLEncoded: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
