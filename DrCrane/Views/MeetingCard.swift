import SwiftUI

/// Shows the next Google Calendar meeting (or the sign-in prompt) above the transcript.
struct MeetingCard: View {
    @Environment(CalendarService.self) private var calendar
    @Environment(CallRecorder.self) private var recorder

    var body: some View {
        VStack(spacing: 8) {
            if let title = recorder.session.meetingTitle, recorder.isActive {
                card(symbol: "record.circle.fill", tint: .red, title: title, subtitle: "Transcribing this meeting")
            } else {
                switch calendar.access {
                case .notConfigured:
                    connectCard(message: "Connect Google Calendar so transcripts are named after your meetings.") {
                        SettingsLink { Text("Set Up") }.buttonStyle(.glass)
                    }
                case .signedOut:
                    connectCard(message: "Sign in to Google to read your upcoming meetings (read-only).") {
                        if calendar.isWorking {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Sign in with Google") { Task { await calendar.signIn() } }
                                .buttonStyle(.glass)
                        }
                    }
                case .signedIn:
                    if let meeting = calendar.nextMeeting {
                        upNext(meeting)
                    }
                }
            }
            if let error = calendar.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private func upNext(_ meeting: Meeting) -> some View {
        let live = calendar.isStartingOrInProgress(meeting)
        let subtitle = live
            ? (meeting.start <= calendar.now ? "Happening now · the transcript will use this name" : "Starting \(relative(meeting.start)) · the transcript will use this name")
            : "Up next \(relative(meeting.start)) at \(meeting.start.formatted(date: .omitted, time: .shortened))"
        return card(symbol: "calendar", tint: .accentColor, title: meeting.title, subtitle: subtitle)
            .overlay(alignment: .topTrailing) {
                if !recorder.isActive {
                    Button {
                        calendar.dismiss(meeting)
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Don't use this meeting")
                    .padding(10)
                }
            }
    }

    private func relative(_ date: Date) -> String {
        date.formatted(.relative(presentation: .named, unitsStyle: .wide))
    }

    private func card(symbol: String, tint: Color, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1)
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private func connectCard<Action: View>(message: String, @ViewBuilder action: () -> Action) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar.badge.plus")
                .font(.title2)
                .foregroundStyle(.tint)
            Text(message).font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            action()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}
