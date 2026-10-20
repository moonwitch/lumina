import AppKit
import EventKit
import SwiftUI

@MainActor
final class CalendarService {
    static let shared = CalendarService()

    private lazy var store = EKEventStore()

    var isAuthorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func requestAccess() async -> Bool {
        if isAuthorized { return true }
        return (try? await store.requestFullAccessToEvents()) ?? false
    }

    func events(days: Int) -> [EKEvent] {
        guard isAuthorized else { return [] }
        let start = Calendar.current.startOfDay(for: Date())
        guard let end = Calendar.current.date(byAdding: .day, value: days, to: start) else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
    }

    /// The current or next meeting in the coming hours, shown above suggestions.
    func upcomingSuggestions() -> [ResultItem] {
        guard Feature.calendar.isOn, isAuthorized else { return [] }
        let now = Date()
        let soon = now.addingTimeInterval(4 * 3600)
        return events(days: 1)
            .filter { !$0.isAllDay && $0.endDate > now && $0.startDate < soon }
            .prefix(2)
            .map { var item = item(for: $0, relative: true); item.section = "Upcoming"; return item }
    }

    func item(for event: EKEvent, relative: Bool) -> ResultItem {
        let time = event.isAllDay
            ? "All day"
            : "\(event.startDate.formatted(date: .omitted, time: .shortened)) – \(event.endDate.formatted(date: .omitted, time: .shortened))"
        var subtitle = time
        if relative, !event.isAllDay {
            let now = Date()
            if event.startDate <= now {
                subtitle = "Now · " + time
            } else {
                let minutes = Int(event.startDate.timeIntervalSince(now) / 60)
                subtitle = (minutes < 60 ? "in \(minutes) min" : "in \(minutes / 60) h \(minutes % 60) min") + " · " + time
            }
        } else if let calendar = event.calendar?.title {
            subtitle += " · " + calendar
        }

        var actions: [ItemAction] = []
        let meeting = Self.meetingURL(for: event)
        if let meeting { actions.append(.open(meeting, title: "Join Meeting")) }
        if let id = event.calendarItemIdentifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let url = URL(string: "ical://ekevent/\(id)?method=show&options=more") {
            actions.append(.open(url, title: "Open in Calendar"))
        }
        actions.append(.copy("\(event.title ?? "") — \(time)", title: "Copy Details"))

        let color = event.calendar.map { Color(nsColor: $0.color) } ?? .red
        return ResultItem(
            id: "event:" + event.calendarItemIdentifier, title: event.title ?? "Untitled Event", subtitle: subtitle,
            icon: .symbol(meeting == nil ? "calendar" : "video.fill", color),
            accessory: meeting == nil ? "Event" : "Join", recordsUsage: false, actions: actions
        )
    }

    static func meetingURL(for event: EKEvent) -> URL? {
        let haystack = [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }.joined(separator: " ")
        let pattern = #"https://[^\s<>"]*(zoom\.us|meet\.google\.com|teams\.microsoft\.com|teams\.live\.com|webex\.com|whereby\.com|around\.co|facetime\.apple\.com)[^\s<>"]*"#
        return haystack.firstMatch(pattern)?.first.flatMap { $0 }.flatMap(URL.init(string:))
    }
}

@MainActor
final class ScheduleMode: LauncherMode {
    let title = "My Schedule"
    let placeholder = "Search events…"
    let symbol = "calendar"

    func items(for query: String) async -> [ResultItem] {
        let service = CalendarService.shared
        guard service.isAuthorized else {
            return [ResultItem(
                id: "calendar:grant", title: "Allow Calendar Access", subtitle: "Lumina reads your events to show what's next",
                icon: .symbol("calendar.badge.plus", .red), recordsUsage: false,
                actions: [ItemAction(title: "Grant Access", symbol: "checkmark.shield") { launcher in
                    Task {
                        if await service.requestAccess() {
                            launcher.refresh()
                        } else {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                        }
                    }
                }]
            )]
        }

        let calendar = Calendar.current
        let items = service.events(days: 7)
            .filter { $0.endDate > Date() || $0.isAllDay }
            .map { event -> ResultItem in
                var item = service.item(for: event, relative: calendar.isDateInToday(event.startDate))
                item.section = Self.dayTitle(event.startDate)
                return item
            }
        guard !items.isEmpty else {
            return [ResultItem(id: "calendar:none", title: "No upcoming events this week", icon: .symbol("calendar", .gray),
                               recordsUsage: false, actions: [])]
        }
        return filterItems(items, query)
    }

    private static func dayTitle(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.wide).month().day())
    }
}
