import Foundation

struct GoogleAPIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Read-only calls to the Google Calendar v3 API.
enum GoogleCalendarAPI {
    private struct CalendarList: Decodable {
        struct Item: Decodable {
            let id: String
            let selected: Bool?
            let primary: Bool?
        }
        let items: [Item]?
    }

    private struct ErrorBody: Decodable {
        struct Inner: Decodable { let message: String? }
        let error: Inner?
    }

    private struct Events: Decodable {
        struct When: Decodable {
            let dateTime: String?
            let date: String?
        }
        struct Attendee: Decodable {
            let isSelf: Bool?
            let responseStatus: String?
            enum CodingKeys: String, CodingKey {
                case isSelf = "self"
                case responseStatus
            }
        }
        struct Event: Decodable {
            let id: String
            let summary: String?
            let status: String?
            let eventType: String?
            let start: When?
            let end: When?
            let attendees: [Attendee]?
        }
        let items: [Event]?
    }

    /// Timed (non all-day) meetings across the calendars you have turned on, between `from` and `to`.
    static func meetings(token: String, from: Date, to: Date) async throws -> [Meeting] {
        let list: CalendarList = try await get(
            "https://www.googleapis.com/calendar/v3/users/me/calendarList",
            query: ["minAccessRole": "reader", "fields": "items(id,selected,primary)"],
            token: token)

        let calendarIDs = (list.items ?? [])
            .filter { ($0.selected ?? false) || ($0.primary ?? false) }
            .map(\.id)
            .filter { !$0.contains("#holiday@") && !$0.contains("addressbook#contacts@") }

        let formatter = ISO8601DateFormatter()
        let timeMin = formatter.string(from: from)
        let timeMax = formatter.string(from: to)

        var meetings: [Meeting] = []
        try await withThrowingTaskGroup(of: (String, Events).self) { group in
            for id in calendarIDs {
                group.addTask {
                    let path = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
                    let events: Events = try await get(
                        "https://www.googleapis.com/calendar/v3/calendars/\(path)/events",
                        query: ["timeMin": timeMin, "timeMax": timeMax, "singleEvents": "true",
                                "orderBy": "startTime", "maxResults": "50",
                                "fields": "items(id,summary,status,eventType,start,end,attendees(self,responseStatus))"],
                        token: token)
                    return (id, events)
                }
            }
            for try await (calendarID, events) in group {
                for event in events.items ?? [] {
                    guard event.status != "cancelled",
                          event.eventType == nil || event.eventType == "default",
                          event.attendees?.first(where: { $0.isSelf == true })?.responseStatus != "declined",
                          let startText = event.start?.dateTime, let endText = event.end?.dateTime,
                          let start = formatter.date(from: startText), let end = formatter.date(from: endText)
                    else { continue }
                    let title = (event.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    meetings.append(Meeting(id: "\(calendarID)-\(event.id)-\(Int(start.timeIntervalSince1970))",
                                            title: title.isEmpty ? "Untitled meeting" : title,
                                            start: start, end: end))
                }
            }
        }

        // The same invite can appear on several calendars.
        var seen = Set<String>()
        return meetings
            .sorted { $0.start < $1.start }
            .filter { seen.insert("\($0.title)-\(Int($0.start.timeIntervalSince1970))").inserted }
    }

    private static func get<T: Decodable>(_ url: String, query: [String: String], token: String) async throws -> T {
        var components = URLComponents(string: url)!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error?.message
            throw GoogleAPIError(message: "Google Calendar error \(http.statusCode): \(message ?? "request failed")")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
