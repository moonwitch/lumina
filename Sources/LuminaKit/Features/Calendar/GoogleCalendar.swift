import Foundation

enum GoogleScope: String, CaseIterable {
    case calendar = "https://www.googleapis.com/auth/calendar.readonly"
    case tasks = "https://www.googleapis.com/auth/tasks.readonly"
    case gmail = "https://www.googleapis.com/auth/gmail.readonly"
}

/// Shared pagination for Google's read-only list APIs. The transport is injectable for tests.
enum GoogleAPI {
    private struct Page<Item: Decodable>: Decodable {
        let items: [Item]?
        let nextPageToken: String?
    }

    static func list<Item: Decodable>(_ type: Item.Type, url: URL, token: String,
                                     query: [URLQueryItem] = [],
                                     send: (URLRequest) async throws -> Data = HTTP.data) async throws -> [Item] {
        var result: [Item] = []
        var pageToken: String?
        repeat {
            try Task.checkCancellation()
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            components.queryItems = query + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            let request = HTTP.request(components.url!, headers: ["Authorization": "Bearer \(token)"])
            let page = try HTTP.decode(Page<Item>.self, from: try await send(request))
            result += page.items ?? []
            pageToken = page.nextPageToken.flatMap { $0.isEmpty ? nil : $0 }
        } while pageToken != nil
        return result
    }
}

enum GoogleDate {
    static func day(_ string: String, timeZone: TimeZone = .current) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter.date(from: String(string.prefix(10)))
    }

    static func timestamp(_ string: String, timeZone: String? = nil) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: string) { return date }
        // Calendar also permits a local dateTime with a separate IANA timeZone.
        guard let timeZone, let zone = TimeZone(identifier: timeZone) else { return nil }
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = zone
        local.isLenient = false
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss"] {
            local.dateFormat = format
            if let date = local.date(from: string) { return date }
        }
        return nil
    }
}

struct GoogleCalendarEntry: Decodable {
    let id: String
    let summary: String?
    let summaryOverride: String?
    let backgroundColor: String?
    let selected: Bool?
    let primary: Bool?
}

struct GoogleCalendarEvent: Decodable {
    struct EventDate: Decodable {
        let date: String?
        let dateTime: String?
        let timeZone: String?

        var value: Date? {
            if let dateTime { return GoogleDate.timestamp(dateTime, timeZone: timeZone) }
            return date.flatMap { GoogleDate.day($0) }
        }
    }
    struct Conference: Decodable {
        struct EntryPoint: Decodable {
            let entryPointType: String?
            let uri: String?
        }
        let entryPoints: [EntryPoint]?
    }
    struct Attendee: Decodable {
        let isSelf: Bool?
        let responseStatus: String?
        private enum CodingKeys: String, CodingKey { case isSelf = "self", responseStatus }
    }

    let id: String
    let summary: String?
    let status: String?
    let start: EventDate?
    let end: EventDate?
    let htmlLink: String?
    let hangoutLink: String?
    let description: String?
    let location: String?
    let conferenceData: Conference?
    let attendees: [Attendee]?

    func event(in calendar: GoogleCalendarEntry) -> ScheduleEvent? {
        guard status != "cancelled",
              attendees?.contains(where: { $0.isSelf == true && $0.responseStatus == "declined" }) != true,
              let startDate = start?.value, let endDate = end?.value, endDate > startDate else { return nil }
        let conferenceURL = conferenceData?.entryPoints?
            .first { $0.entryPointType == "video" }?.uri.flatMap(URL.init(string:))
        let meetingURL = conferenceURL ?? hangoutLink.flatMap(URL.init(string:))
            ?? MeetingLink.find(in: [location, description].compactMap { $0 }.joined(separator: " "))
        return ScheduleEvent(
            id: "google:\(calendar.id):\(id)", title: summary ?? "Untitled Event",
            startDate: startDate, endDate: endDate, isAllDay: start?.date != nil,
            calendarTitle: calendar.summaryOverride ?? calendar.summary ?? "Google Calendar",
            colorHex: calendar.backgroundColor, meetingURL: meetingURL,
            openURL: htmlLink.flatMap(URL.init(string:)), openTitle: "Open in Google Calendar"
        )
    }
}

enum GoogleCalendarAPI {
    static func events(token: String, start: Date, end: Date,
                       send: (URLRequest) async throws -> Data = HTTP.data) async throws -> [ScheduleEvent] {
        let base = URL(string: "https://www.googleapis.com/calendar/v3")!
        let calendars = try await GoogleAPI.list(GoogleCalendarEntry.self,
            url: base.appendingPathComponent("users/me/calendarList"), token: token,
            query: [URLQueryItem(name: "minAccessRole", value: "reader"),
                    URLQueryItem(name: "maxResults", value: "250")], send: send)
        let formatter = ISO8601DateFormatter()
        var events: [ScheduleEvent] = []
        for calendar in calendars where calendar.primary == true || calendar.selected != false {
            let url = base.appendingPathComponent("calendars").appendingPathComponent(calendar.id)
                .appendingPathComponent("events")
            let page = try await GoogleAPI.list(GoogleCalendarEvent.self, url: url, token: token,
                query: [URLQueryItem(name: "timeMin", value: formatter.string(from: start)),
                        URLQueryItem(name: "timeMax", value: formatter.string(from: end)),
                        URLQueryItem(name: "singleEvents", value: "true"),
                        URLQueryItem(name: "orderBy", value: "startTime"),
                        URLQueryItem(name: "showDeleted", value: "false"),
                        URLQueryItem(name: "maxResults", value: "2500")], send: send)
            events += page.compactMap { $0.event(in: calendar) }
        }
        return events.sorted { $0.startDate < $1.startDate }
    }
}
