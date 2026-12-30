import AppKit
import Security
import SwiftUI

struct APIError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Secret: String {
    case linearAPIKey = "linear.apiKey"
    case jiraToken = "jira.token"
    case slackToken = "slack.token"
    case googleClientSecret = "google.clientSecret"
    case googleRefreshToken = "google.refreshToken"
    case googleScopes = "google.scopes"
}

/// API tokens live in the login keychain, cached in memory after the first read.
@MainActor
enum Keychain {
    private static let service = "app.lumina.Lumina"
    private static var cache: [Secret: String?] = [:]

    static func get(_ secret: Secret) -> String? {
        if let cached = cache[secret] { return cached }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: secret.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let value = SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess
            ? (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
            : nil
        cache[secret] = .some(value)
        return value
    }

    static func set(_ value: String?, for key: Secret) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
        ]
        SecItemDelete(base as CFDictionary)
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        cache[key] = .some(trimmed?.isEmpty == false ? trimmed : nil)
        guard let trimmed, !trimmed.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(trimmed.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    static func has(_ secret: Secret) -> Bool { get(secret) != nil }
}

enum HTTP {
    static func request(_ url: URL, method: String = "GET", headers: [String: String] = [:],
                        json: Any? = nil, form: [String: String]? = nil) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        if let json {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: json)
        } else if let form {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var components = URLComponents()
            components.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
            request.httpBody = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
                .data(using: .utf8)
        }
        return request
    }

    static func data(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let body = String(decoding: data.prefix(240), as: UTF8.self)
            throw APIError(status == 401 || status == 403 ? "Not authorized (\(status)) — check your credentials" : "HTTP \(status): \(body)")
        }
        return data
    }

    static func json<T: Decodable>(_ type: T.Type, _ request: URLRequest) async throws -> T {
        try decode(type, from: try await data(request))
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: string) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            if let date = formatter.date(from: string) { return date }
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds, .withTimeZone]
            return formatter.date(from: string.replacingOccurrences(of: #"([+-]\d\d)(\d\d)$"#, with: "$1:$2", options: .regularExpression)) ?? .distantPast
        }
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw APIError("Unexpected response: \(error.localizedDescription)")
        }
    }
}

/// A list fetched from a CLI or web API: loads once and filters locally,
/// or with `remoteSearch` asks the source again for each query.
@MainActor
final class RemoteListMode: LauncherMode {
    let title: String
    let placeholder: String
    let symbol: String
    let showsDetail: Bool
    private let remoteSearch: Bool
    private let setupTab: SettingsTab?
    private let load: @MainActor (String) async throws -> [ResultItem]
    private var loadTask: Task<[ResultItem], Error>?
    private var hasResults = false

    init(title: String, placeholder: String = "Filter…", symbol: String, showsDetail: Bool = false,
         remoteSearch: Bool = false, setupTab: SettingsTab? = .extensions,
         load: @escaping @MainActor (String) async throws -> [ResultItem]) {
        self.title = title
        self.placeholder = placeholder
        self.symbol = symbol
        self.showsDetail = showsDetail
        self.remoteSearch = remoteSearch
        self.setupTab = setupTab
        self.load = load
    }

    func search(_ query: String, update: @escaping @MainActor ([ResultItem]) -> Void) async {
        let q = query.trimmingCharacters(in: .whitespaces)
        if remoteSearch {
            guard !q.isEmpty else {
                update([message("Type to search \(title.replacingOccurrences(of: "Search ", with: ""))…", symbol: "magnifyingglass")])
                return
            }
            if !hasResults { update([message("Searching…", symbol: "hourglass")]) }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            do {
                let items = try await load(q)
                guard !Task.isCancelled else { return }
                hasResults = true
                update(withReload(items))
            } catch {
                guard !Task.isCancelled else { return }
                update([errorItem(error)])
            }
            return
        }

        if loadTask == nil {
            update([message("Loading…", symbol: "hourglass")])
            let load = self.load
            loadTask = Task { try await load("") }
        }
        do {
            let items = try await loadTask!.value
            guard !Task.isCancelled else { return }
            update(withReload(filterItems(items, q)))
        } catch {
            loadTask = nil
            guard !Task.isCancelled else { return }
            update([errorItem(error)])
        }
    }

    func handleKey(_ event: NSEvent, launcher: Launcher) -> Bool {
        guard event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "r" else { return false }
        reload(launcher)
        return true
    }

    private func reload(_ launcher: Launcher) {
        loadTask = nil
        hasResults = false
        launcher.refresh()
    }

    private func withReload(_ items: [ResultItem]) -> [ResultItem] {
        guard !items.isEmpty else { return [message("Nothing here", symbol: "tray")] }
        return items.map { item in
            var item = item
            item.actions.append(ItemAction(title: "Reload", symbol: "arrow.clockwise") { [weak self] in self?.reload($0) })
            return item
        }
    }

    private func message(_ text: String, symbol: String) -> ResultItem {
        ResultItem(id: "message", title: text, icon: .symbol(symbol, .gray), recordsUsage: false, actions: [])
    }

    private func errorItem(_ error: Error) -> ResultItem {
        var actions = [ItemAction(title: "Try Again", symbol: "arrow.clockwise") { [weak self] in self?.reload($0) }]
        if let setupTab {
            actions.append(ItemAction(title: "Open Settings", symbol: "gearshape") { launcher in
                launcher.hide(keepState: true)
                SettingsWindowController.shared.show(tab: setupTab)
            })
        }
        return ResultItem(id: "error", title: error.localizedDescription, subtitle: "↵ to retry",
                          icon: .symbol("exclamationmark.triangle.fill", .orange), recordsUsage: false, actions: actions)
    }
}

extension Color {
    /// `#RRGGBB` or `RRGGBB`.
    init?(hex: String?) {
        guard let hex, let value = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

extension Date {
    var shortRelative: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: self, relativeTo: Date())
    }
}
