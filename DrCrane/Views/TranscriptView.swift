import SwiftUI

struct TranscriptView: View {
    let session: CallSession

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if session.utterances.isEmpty && session.partials.isEmpty {
                        EmptyState(status: session.status)
                    }
                    ForEach(session.utterances) { utterance in
                        Row(speaker: utterance.speaker, text: utterance.text,
                            time: utterance.timestamp, isLive: false)
                            .id(utterance.id)
                    }
                    ForEach(Speaker.allCases, id: \.self) { speaker in
                        if let partial = session.partials[speaker] {
                            Row(speaker: speaker, text: partial, time: nil, isLive: true)
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(20)
            }
            .onChange(of: session.utterances.count) {
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom") }
            }
            .onChange(of: session.partials) {
                proxy.scrollTo("bottom")
            }
        }
    }

    private struct Row: View {
        let speaker: Speaker
        let text: String
        let time: Date?
        let isLive: Bool

        var body: some View {
            VStack(alignment: speaker == .you ? .trailing : .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(speaker.rawValue).fontWeight(.semibold)
                    if let time {
                        Text(time, format: .dateTime.hour().minute().second())
                    } else {
                        Text("live")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Text(text)
                    .italic(isLive)
                    .foregroundStyle(isLive ? .secondary : .primary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(bubbleColor, in: .rect(cornerRadius: 16))
            }
            .frame(maxWidth: .infinity, alignment: speaker == .you ? .trailing : .leading)
        }

        private var bubbleColor: Color {
            speaker == .you ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.14)
        }
    }

    private struct EmptyState: View {
        let status: RecordingStatus

        var body: some View {
            VStack(spacing: 10) {
                Image(systemName: "waveform.badge.mic")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text(status == .recording ? "Listening…" : "Ready when you are")
                    .font(.title3.weight(.semibold))
                Text("Start a Meet, Zoom, Teams or FaceTime call, then press Start Transcribing. Your voice appears as \"You\", everyone else as \"Call\".")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 80)
        }
    }
}
