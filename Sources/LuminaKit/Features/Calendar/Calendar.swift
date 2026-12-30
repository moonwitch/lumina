import AppKit
import EventKit
import SwiftUI

struct ScheduleEvent {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let calendarTitle: String
    var colorHex: String? = nil
    var color: Color? = nil
    let meetingURL: URL?
    let openURL: URL?
    let openTitle: String
}

enum MeetingLink {
    static func find(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let matches = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        let domains = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                       "webex.com", "whereby.com", "around.co", "facetime.apple.com"]
        return matches.compactMap(\.url).first { url in
            guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
            return domains.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }
}

@MainActor
final class CalendarService {
    static let shared = CalendarService()

    private lazy var store = EKEventStore()
    private var googleCache: (events: [ScheduleEvent], start: Date, fetchedAt: Date, session: UUID)?
    private var googleLoad: (id: UUID, session: UUID, task: Task<[ScheduleEvent], Error>)?

    /// This permission applies only to the optional macOS Calendar source.
    var isAuthorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func requestAccess() async -> Bool {
        if isAuthorized { return true }
        return (try? await store.requestFullAccessToEvents()) ?? false
    }

    func events(days: Int, force: Bool = false) async throws -> [ScheduleEvent] {
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: days, to: start)!
        if Settings.shared.data.calendarSource == .google {
            let auth = GoogleAuth.shared
            guard auth.hasAccess(to: .calendar) else {
                throw APIError("Connect Google Calendar in Settings → Extensions, then reconnect Google to grant Calendar access")
            }
            let session = auth.sessionID
            if !force, let cache = googleCache, cache.session == session, cache.start == start,
               Date().timeIntervalSince(cache.fetchedAt) < 60 {
                return cache.events.filter { $0.startDate < end && $0.endDate > start }
            }
            if googleLoad?.session != session || force {
                googleLoad?.task.cancel()
                googleLoad = nil
            }
            if googleLoad == nil {
                googleLoad = (UUID(), session, Task {
                    let token = try await auth.token(for: .calendar)
                    let weekEnd = Calendar.current.date(byAdding: .day, value: 7, to: start)!
                    return try await GoogleCalendarAPI.events(token: token, start: start, end: weekEnd)
                })
            }
            let load = googleLoad!
            do {
                let events = try await load.task.value
                guard auth.sessionID == session else { throw CancellationError() }
                if googleLoad?.id == load.id {
                    googleCache = (events, start, Date(), session)
                    googleLoad = nil
                }
                return events.filter { $0.startDate < end && $0.endDate > start }
            } catch {
                if googleLoad?.id == load.id { googleLoad = nil }
                throw error
            }
        }
        guard isAuthorized else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate).map { event in
            let identifier = event.calendarItemIdentifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
            let text = [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }.joined(separator: " ")
            return ScheduleEvent(
                id: event.calendarItemIdentifier, title: event.title ?? "Untitled Event",
                startDate: event.startDate, endDate: event.endDate, isAllDay: event.isAllDay,
                calendarTitle: event.calendar?.title ?? "macOS Calendar",
                color: event.calendar.map { Color(nsColor: $0.color) }, meetingURL: MeetingLink.find(in: text),
                openURL: URL(string: "ical://ekevent/\(identifier)?method=show&options=more"), openTitle: "Open in Calendar"
            )
        }.sorted { $0.startDate < $1.startDate }
    }

    func upcomingSuggestions() async -> [ResultItem] {
        guard Feature.calendar.isOn else { return [] }
        let source = Settings.shared.data.calendarSource
        do {
            let events = try await events(days: 2)
            guard source == Settings.shared.data.calendarSource else { return [] }
            let now = Date()
            return events.filter { !$0.isAllDay && $0.endDate > now && $0.startDate < now.addingTimeInterval(4 * 3600) }
                .prefix(2).map { var item = item(for: $0, relative: true); item.section = "Upcoming"; return item }
        } catch is CancellationError {
            return []
        } catch {
            guard source == .google else { return [] }
            return [Self.connectionItem(error.localizedDescription)]
        }
    }

    func item(for event: ScheduleEvent, relative: Bool) -> ResultItem {
        let time = event.isAllDay ? "All day"
            : "\(event.startDate.formatted(date: .omitted, time: .shortened)) – \(event.endDate.formatted(date: .omitted, time: .shortened))"
        var subtitle = time
        if relative, !event.isAllDay {
            if event.startDate <= Date() {
                subtitle = "Now · " + time
            } else {
                let minutes = Int(event.startDate.timeIntervalSinceNow / 60)
                subtitle = (minutes < 60 ? "in \(minutes) min" : "in \(minutes / 60) h \(minutes % 60) min") + " · " + time
            }
        }
        subtitle += " · " + event.calendarTitle
        var actions: [ItemAction] = []
        if let meeting = event.meetingURL { actions.append(.open(meeting, title: "Join Meeting")) }
        if let url = event.openURL { actions.append(.open(url, title: event.openTitle)) }
        actions.append(.copy("\(event.title) — \(time)", title: "Copy Details"))
        return ResultItem(
            id: "event:" + event.id, title: event.title, subtitle: subtitle,
            icon: .symbol(event.meetingURL == nil ? "calendar" : "video.fill", event.color ?? Color(hex: event.colorHex) ?? .red),
            accessory: event.meetingURL == nil ? "Event" : "Join", recordsUsage: false, actions: actions
        )
    }

    static func connectionItem(_ message: String) -> ResultItem {
        ResultItem(id: "calendar:connection", title: "Check Google Calendar Connection", subtitle: message,
                   icon: .symbol("exclamationmark.triangle", .orange), recordsUsage: false,
                   actions: [ItemAction(title: "Open Google Settings", symbol: "gearshape") { launcher in
                       launcher.hide(keepState: true)
                       SettingsWindowController.shared.show(tab: .extensions)
                   }, ItemAction(title: "Try Again", symbol: "arrow.clockwise") { $0.refresh() }])
    }
}

@MainActor
final class ScheduleMode: LauncherMode {
    let title = "My Schedule"
    let placeholder = "Search events and tasks…"
    let symbol = "calendar"
    private var forceReload = false
    private var hasResults = false

    func search(_ query: String, update: @escaping @MainActor ([ResultItem]) -> Void) async {
        if !hasResults || forceReload {
            update([ResultItem(id: "calendar:loading", title: "Loading schedule…", icon: .symbol("hourglass", .gray),
                               recordsUsage: false, actions: [])])
        }
        let items = await items(for: query)
        guard !Task.isCancelled else { return }
        hasResults = true
        update(items)
    }

    func handleKey(_ event: NSEvent, launcher: Launcher) -> Bool {
        guard event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "r" else { return false }
        forceReload = true
        launcher.refresh()
        return true
    }

    func items(for query: String) async -> [ResultItem] {
        guard Feature.calendar.isOn else { return [] }
        let service = CalendarService.shared
        let source = Settings.shared.data.calendarSource
        let force = forceReload
        forceReload = false
        var notices: [ResultItem] = []
        var datedItems: [(Date, ResultItem)] = []
        if source == .macOS, !service.isAuthorized {
            notices.append(ResultItem(
                id: "calendar:grant", title: "Allow macOS Calendar Access", subtitle: "Or choose Google Calendar in Settings → Extensions",
                icon: .symbol("calendar.badge.plus", .red), recordsUsage: false,
                actions: [ItemAction(title: "Grant Access", symbol: "checkmark.shield") { launcher in
                    Task {
                        if await service.requestAccess() { launcher.refresh() }
                        else { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!) }
                    }
                }, ItemAction(title: "Use Google Calendar", symbol: "gearshape") { launcher in
                    launcher.hide(keepState: true)
                    SettingsWindowController.shared.show(tab: .extensions)
                }]
            ))
        } else {
            do {
                let events = try await service.events(days: 7, force: force)
                datedItems += events.filter { $0.endDate > Date() }.map { event in
                    var item = service.item(for: event, relative: Calendar.current.isDateInToday(event.startDate))
                    item.section = Self.dayTitle(max(event.startDate, Calendar.current.startOfDay(for: Date())))
                    return (max(event.startDate, Calendar.current.startOfDay(for: Date())), item)
                }
            } catch is CancellationError { return [] }
            catch { notices.append(CalendarService.connectionItem(error.localizedDescription)) }
        }

        if Feature.googleTasks.isOn {
            do {
                let tasks = try await GoogleTasks.load(force: force)
                let end = Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: Date()))!
                datedItems += tasks.compactMap { task in
                    guard let due = task.dueDate, due < end else { return nil }
                    var item = task.item
                    item.section = due < Calendar.current.startOfDay(for: Date()) ? "Overdue" : Self.dayTitle(due)
                    return (due, item)
                }
            } catch {
                notices.append(ResultItem(id: "tasks:connection", title: "Check Google Tasks Connection", subtitle: error.localizedDescription,
                    icon: .symbol("exclamationmark.triangle", .orange), recordsUsage: false,
                    actions: [ItemAction(title: "Open Google Settings", symbol: "gearshape") { launcher in
                        launcher.hide(keepState: true)
                        SettingsWindowController.shared.show(tab: .extensions)
                    }]))
            }
        }
        guard !Task.isCancelled, source == Settings.shared.data.calendarSource else { return [] }
        let items = datedItems.sorted { $0.0 < $1.0 }.map(\.1)
        if items.isEmpty, notices.isEmpty {
            return [ResultItem(id: "calendar:none", title: "No upcoming events or tasks this week", icon: .symbol("calendar", .gray),
                               recordsUsage: false, actions: [])]
        }
        return notices + filterItems(items, query)
    }

    private static func dayTitle(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.wide).month().day())
    }
}
