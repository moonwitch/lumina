import Foundation
import Testing
@testable import LuminaKit

@Suite struct SettingsIntegrationTests {
    @Test func migratesOlderSettingsAndPersistsAppVisibility() throws {
        var settings = try JSONDecoder().decode(SettingsData.self, from: Data(#"{"googleClientID":"existing-client"}"#.utf8))
        #expect(settings.googleClientID == "existing-client")
        #expect(settings.calendarSource == .macOS)
        #expect(settings.hiddenAppPaths.isEmpty)
        #expect(!settings.isOn(.windowManagement))
        #expect(!settings.isOn(.googleTasks))
        settings.calendarSource = .google
        settings.hiddenAppPaths = ["/System/Applications/Calendar.app"]
        let restored = try JSONDecoder().decode(SettingsData.self, from: JSONEncoder().encode(settings))
        #expect(restored == settings)
    }

    @Test @MainActor func hiddenAppsAreExcludedFromCandidates() {
        let calendar = AppEntry(name: "Calendar", path: "/System/Applications/Calendar.app", keywords: [])
        let chrome = AppEntry(name: "Google Chrome", path: "/Applications/Google Chrome.app", keywords: [])
        let visible = AppsProvider.visibleApps([calendar, chrome], hiddenPaths: [calendar.path])
        #expect(visible.map(\.path) == [chrome.path])
        #expect(AppsProvider.visibleApps([calendar, chrome], hiddenPaths: []).count == 2)
    }

    @Test @MainActor func disabledWindowCommandsDoNotReserveShortcuts() {
        var settings = SettingsData()
        settings.commandHotkeys = ["window-leftHalf": .defaultLauncher, "my-schedule": .defaultLauncher,
                                   "removed-command": .defaultLauncher]
        #expect(HotKeyCenter.activeCommandHotkeys(in: settings).keys.sorted() == ["my-schedule"])
        let windows = CommandRegistry.all.filter { $0.id.hasPrefix("window-") }
        #expect(windows.count == WindowAction.allCases.count)
        #expect(windows.allSatisfy { $0.feature == .windowManagement })
        settings.features[Feature.windowManagement.rawValue] = true
        #expect(HotKeyCenter.activeCommandHotkeys(in: settings)["window-leftHalf"] != nil)
        settings.features[Feature.windowManagement.rawValue] = false
        #expect(HotKeyCenter.activeCommandHotkeys(in: settings)["window-leftHalf"] == nil)
        // Keep the user's shortcut so enabling the feature can restore it.
        #expect(settings.commandHotkeys["window-leftHalf"] != nil)
    }

    @Test @MainActor func jiraAndLinearCanBeDisabledIndependently() {
        var settings = SettingsData()
        settings.commandHotkeys = ["jira-search": .defaultLauncher, "linear-search": .defaultLauncher]
        settings.features[Feature.jira.rawValue] = false
        #expect(HotKeyCenter.activeCommandHotkeys(in: settings).keys.sorted() == ["linear-search"])
        settings.features[Feature.jira.rawValue] = true
        settings.features[Feature.linear.rawValue] = false
        #expect(HotKeyCenter.activeCommandHotkeys(in: settings).keys.sorted() == ["jira-search"])
    }

    @Test @MainActor func googleConsentMatchesSelectedServices() {
        var settings = SettingsData()
        #expect(GoogleAuth.requestedScopes(for: settings) == [.gmail])
        settings.calendarSource = .google
        settings.features[Feature.gmail.rawValue] = false
        #expect(GoogleAuth.requestedScopes(for: settings) == [.calendar])
        settings.features[Feature.googleTasks.rawValue] = true
        #expect(GoogleAuth.requestedScopes(for: settings) == [.calendar, .tasks])
        settings.features[Feature.calendar.rawValue] = false
        settings.features[Feature.meetings.rawValue] = false
        #expect(GoogleAuth.requestedScopes(for: settings) == [.tasks])
    }
}

@Suite struct GoogleCalendarTests {
    @Test func parsesTimesAndAllDayDates() throws {
        let event = try JSONDecoder().decode(GoogleCalendarEvent.self, from: Data(#"""
        {"id":"event","summary":"Standup","start":{"dateTime":"2026-10-28T10:00:00.000+01:00"},
         "end":{"dateTime":"2026-10-28T10:30:00+01:00"},
         "htmlLink":"https://calendar.google.com/calendar/event?eid=event",
         "conferenceData":{"entryPoints":[{"entryPointType":"phone","uri":"tel:123"},
          {"entryPointType":"video","uri":"https://meet.google.com/abc-defg-hij"}]}}
        """#.utf8))
        let calendar = try JSONDecoder().decode(GoogleCalendarEntry.self, from: Data(#"{"id":"work","summary":"Work"}"#.utf8))
        let normalized = try #require(event.event(in: calendar))
        #expect(normalized.startDate == GoogleDate.timestamp("2026-10-28T09:00:00Z"))
        #expect(normalized.endDate.timeIntervalSince(normalized.startDate) == 1800)
        #expect(normalized.meetingURL?.host == "meet.google.com")
        #expect(normalized.openTitle == "Open in Google Calendar")
        #expect(!normalized.isAllDay)

        let allDay = try JSONDecoder().decode(GoogleCalendarEvent.self, from: Data(#"""
        {"id":"holiday","start":{"date":"2026-10-28"},"end":{"date":"2026-10-29"}}
        """#.utf8))
        let day = try #require(allDay.event(in: calendar))
        #expect(day.isAllDay)
        #expect(Calendar.current.component(.day, from: day.startDate) == 28)
        #expect(Calendar.current.component(.day, from: day.endDate) == 29)
        #expect(GoogleDate.timestamp("2026-10-28T10:00:00", timeZone: "Europe/Brussels") == normalized.startDate)
    }

    @Test func skipsCancelledDeclinedAndMalformedEvents() throws {
        let calendar = try JSONDecoder().decode(GoogleCalendarEntry.self, from: Data(#"{"id":"work"}"#.utf8))
        for json in [
            #"{"id":"cancelled","status":"cancelled"}"#,
            #"{"id":"missing-end","start":{"date":"2026-10-28"}}"#,
            #"{"id":"declined","start":{"date":"2026-10-28"},"end":{"date":"2026-10-29"},"attendees":[{"self":true,"responseStatus":"declined"}]}"#,
        ] {
            let event = try JSONDecoder().decode(GoogleCalendarEvent.self, from: Data(json.utf8))
            #expect(event.event(in: calendar) == nil)
        }
    }

    @Test func meetingLinksUseActualHostsAndFindLinksInHTML() {
        #expect(MeetingLink.find(in: #"<a href="https://meet.google.com/abc-defg-hij">Join</a>"#)?.host == "meet.google.com")
        #expect(MeetingLink.find(in: "Join https://company.zoom.us/j/123?pwd=hello")?.host == "company.zoom.us")
        #expect(MeetingLink.find(in: "https://meet.google.com.evil.example/call") == nil)
        #expect(MeetingLink.find(in: "https://example.com/meet.google.com/call") == nil)
    }

    @Test func fetchesAllPagesAndSelectedCalendars() async throws {
        var requests: [URLRequest] = []
        let events = try await GoogleCalendarAPI.events(token: "fixture-token",
            start: GoogleDate.day("2026-10-28")!, end: GoogleDate.day("2026-11-04")!) { request in
            requests.append(request)
            let url = try #require(request.url)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let page = query.first { $0.name == "pageToken" }?.value
            let json: String
            if url.path.hasSuffix("calendarList") {
                if page == nil {
                    json = #"{"items":[{"id":"work@example.com","summary":"Work","primary":true}],"nextPageToken":"calendar-page-2"}"#
                } else {
                    json = #"{"items":[{"id":"personal","summary":"Personal","selected":true},{"id":"hidden","selected":false}]}"#
                }
            } else if url.path.contains("work@example.com") {
                if page == nil {
                    json = #"{"items":[{"id":"recurring-1","summary":"Daily","start":{"dateTime":"2026-10-28T10:00:00Z"},"end":{"dateTime":"2026-10-28T11:00:00Z"}}],"nextPageToken":"event-page-2"}"#
                } else {
                    json = #"{"items":[{"id":"recurring-2","summary":"Daily","start":{"dateTime":"2026-10-29T10:00:00Z"},"end":{"dateTime":"2026-10-29T11:00:00Z"}},{"id":"cancelled","status":"cancelled"}]}"#
                }
            } else {
                #expect(url.path.contains("personal"))
                json = #"{"items":[{"id":"recurring-1","summary":"Dentist","start":{"dateTime":"2026-10-28T08:00:00Z"},"end":{"dateTime":"2026-10-28T09:00:00Z"}}]}"#
            }
            return Data(json.utf8)
        }
        #expect(events.map(\.title) == ["Dentist", "Daily", "Daily"])
        #expect(Set(events.map(\.id)).count == 3)
        #expect(requests.count == 5)
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token" })
        for request in requests where request.url?.path.hasSuffix("events") == true {
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            #expect(query.contains(URLQueryItem(name: "singleEvents", value: "true")))
            #expect(query.contains(URLQueryItem(name: "orderBy", value: "startTime")))
        }
    }

    @Test func propagatesConnectionErrors() async {
        do {
            _ = try await GoogleCalendarAPI.events(token: "fixture", start: Date(), end: Date().addingTimeInterval(3600)) { _ in
                throw APIError("Calendar API is disabled")
            }
            Issue.record("Expected the connection error to propagate")
        } catch {
            #expect(error.localizedDescription == "Calendar API is disabled")
        }
    }
}

@Suite struct GoogleTasksTests {
    @Test @MainActor func readsEveryListAndPageAndKeepsOnlyIncompleteTasks() async throws {
        var requests: [URLRequest] = []
        let tasks = try await GoogleTasks.fetch(token: "fixture") { request in
            requests.append(request)
            let url = request.url!
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let page = query.first { $0.name == "pageToken" }?.value
            let json: String
            if url.path.hasSuffix("users/@me/lists") {
                json = page == nil
                    ? #"{"items":[{"id":"work","title":"Work"}],"nextPageToken":"lists-2"}"#
                    : #"{"items":[{"id":"home","title":"Home"}]}"#
            } else if url.path.contains("/work/") {
                json = page == nil
                    ? #"{"items":[{"id":"due","title":"Prepare review","due":"2026-10-28T00:00:00.000Z","status":"needsAction"},{"id":"done","status":"completed"},{"id":"deleted","deleted":true},{"id":"hidden","hidden":true}],"nextPageToken":"tasks-2"}"#
                    : #"{"items":[{"id":"undated","title":"Read notes","status":"needsAction"}]}"#
            } else {
                json = #"{"items":[{"id":"home-task","title":"Groceries","due":"2026-10-29T00:00:00Z"}]}"#
            }
            return Data(json.utf8)
        }
        #expect(tasks.map(\.title) == ["Prepare review", "Groceries", "Read notes"])
        #expect(tasks.first?.listTitle == "Work")
        #expect(tasks.first?.item.id == "google-task:work:due")
        #expect(tasks.last?.dueDate == nil)
        #expect(requests.count == 5)
        for request in requests where request.url?.path.hasSuffix("tasks") == true {
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            #expect(query.contains(URLQueryItem(name: "showCompleted", value: "false")))
        }
    }

    @Test func dueDatesStayOnTheirCalendarDayWestOfUTC() throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let date = try #require(GoogleDate.day("2026-10-28T00:00:00.000Z", timeZone: zone))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        #expect(calendar.component(.day, from: date) == 28)
        #expect(calendar.component(.hour, from: date) == 0)
    }
}
