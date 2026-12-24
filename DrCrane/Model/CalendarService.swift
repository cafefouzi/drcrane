import Foundation
import Observation

struct Meeting: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
}

/// Signs in to Google Calendar (read-only) and keeps track of the upcoming meetings.
@MainActor
@Observable
final class CalendarService {
    enum Access { case notConfigured, signedOut, signedIn }

    /// A meeting counts as "the one being transcribed" this long before it starts.
    static let leadTime: TimeInterval = 10 * 60
    private static let fetchInterval: TimeInterval = 5 * 60

    private(set) var access: Access = .notConfigured
    private(set) var upcoming: [Meeting] = []
    private(set) var now = Date()
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    private(set) var credentials = GoogleCredentials.load()

    private var dismissedIDs: Set<String> = []
    private var lastFetch = Date.distantPast
    private var isFetching = false
    private let auth = GoogleAuth()

    init() {
        updateAccess()
        Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    func saveCredentials(_ new: GoogleCredentials) {
        new.save()
        credentials = new
        updateAccess()
    }

    func signIn() async {
        guard credentials.isComplete else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await auth.signIn(credentials: credentials)
            updateAccess()
            await fetch()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() async {
        await auth.signOut()
        upcoming = []
        errorMessage = nil
        updateAccess()
    }

    func dismiss(_ meeting: Meeting) {
        dismissedIDs.insert(meeting.id)
    }

    /// The in-progress or next meeting, for display.
    var nextMeeting: Meeting? {
        upcoming.first { !dismissedIDs.contains($0.id) && $0.end > now }
    }

    /// The meeting a recording started right now should be named after, if any.
    func meetingForRecording(at date: Date = Date()) -> Meeting? {
        upcoming
            .filter { !dismissedIDs.contains($0.id)
                && $0.start.addingTimeInterval(-Self.leadTime) <= date && $0.end > date }
            .min { abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date)) }
    }

    func isStartingOrInProgress(_ meeting: Meeting) -> Bool {
        meeting.start.addingTimeInterval(-Self.leadTime) <= now
    }

    private func updateAccess() {
        if !credentials.isComplete {
            access = .notConfigured
        } else if GoogleAuth.hasRefreshToken {
            access = .signedIn
        } else {
            access = .signedOut
        }
    }

    private func tick() {
        now = Date()
        guard access == .signedIn, now.timeIntervalSince(lastFetch) >= Self.fetchInterval else { return }
        Task { await fetch() }
    }

    private func fetch() async {
        guard access == .signedIn, !isFetching else { return }
        isFetching = true
        defer { isFetching = false }
        lastFetch = Date()
        do {
            let token = try await auth.validAccessToken(credentials: credentials)
            let start = Date().addingTimeInterval(-3600)
            upcoming = try await GoogleCalendarAPI.meetings(token: token, from: start,
                                                            to: Date().addingTimeInterval(24 * 3600))
            errorMessage = nil
        } catch GoogleAuthError.signedOut {
            updateAccess()
            upcoming = []
            errorMessage = GoogleAuthError.signedOut.localizedDescription
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
