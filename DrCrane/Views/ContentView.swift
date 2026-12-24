import SwiftUI
import AppKit

struct ContentView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(CallRecorder.self) private var recorder
    @Environment(CalendarService.self) private var calendar
    @State private var showConsent = false
    @State private var library = TranscriptLibrary()

    private var session: CallSession { recorder.session }

    var body: some View {
        VStack(spacing: 0) {
            MeetingCard()
            if !recorder.isActive {
                RecentTranscriptsPanel(library: library, folder: settings.outputFolder)
            }
            TranscriptView(session: session)
            Divider().opacity(0.4)
            controlBar
        }
        .frame(minWidth: 520, minHeight: 560)
        .background(.background)
        .task { library.refresh(folder: settings.outputFolder) }
        .onChange(of: settings.outputFolder) { library.refresh(folder: settings.outputFolder) }
        .onChange(of: session.status) { library.refresh(folder: settings.outputFolder) }
        // Files can be deleted in Finder while the app is open, so re-scan on return and while idle.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            library.refresh(folder: settings.outputFolder)
        }
        .task(id: recorder.isActive) {
            guard !recorder.isActive else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                library.refresh(folder: settings.outputFolder)
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                StatusPill(status: session.status)
            }
            ToolbarItem {
                Button("Reveal Transcript", systemImage: "doc.text.magnifyingglass") {
                    if let url = session.fileURL {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                .disabled(session.fileURL == nil)
            }
        }
        .sheet(isPresented: $showConsent) {
            ConsentSheet {
                settings.hasAcknowledgedConsent = true
                showConsent = false
                Task { await recorder.start(settings: settings, meeting: calendar.meetingForRecording()) }
            } onCancel: {
                showConsent = false
            }
        }
    }

    private var controlBar: some View {
        VStack(spacing: 14) {
            if case .failed(let message) = session.status {
                Banner(text: message, symbol: "exclamationmark.triangle.fill", tint: .red)
            } else if let notice = session.notice {
                Banner(text: notice, symbol: "info.circle.fill", tint: .orange)
            }
            callAudioBanner

            HStack(spacing: 16) {
                folderButton
                Spacer(minLength: 12)
                Toggle(isOn: Bindable(settings).captureSystemAudio) {
                    Label("Call audio", systemImage: "speaker.wave.2.fill")
                }
                .toggleStyle(.button)
                .disabled(recorder.isActive)
                .help("Also transcribe what your Mac is playing (Meet, Zoom, Teams, FaceTime)")
                recordButton
            }
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 0))
    }

    @ViewBuilder
    private var callAudioBanner: some View {
        switch session.callAudio {
        case .off:
            EmptyView()
        case .active:
            Banner(text: "Hearing the call. The other side is labeled “Call”.", symbol: "waveform", tint: .green)
        case .quiet:
            Banner(text: "Waiting for call audio… Nothing is playing from your call app yet.",
                   symbol: "waveform.slash", tint: .orange)
        case .unavailable(let message):
            VStack(alignment: .leading, spacing: 8) {
                Banner(text: "Call audio is NOT being captured, so everyone is labeled “You”. \(message)",
                       symbol: "exclamationmark.triangle.fill", tint: .red)
                Button("Open Screen & System Audio Settings", systemImage: "gearshape") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
        }
    }

    private var folderButton: some View {
        Button {
            settings.chooseOutputFolder()
        } label: {
            Label(settings.outputFolder?.lastPathComponent ?? "Choose folder…",
                  systemImage: "folder")
                .lineLimit(1)
        }
        .buttonStyle(.glass)
        .disabled(recorder.isActive)
        .help(settings.outputFolder?.path ?? "Where transcripts are saved as Markdown")
    }

    private var recordButton: some View {
        Button {
            if recorder.isActive {
                Task { await recorder.stop() }
            } else if !settings.hasAcknowledgedConsent {
                showConsent = true
            } else {
                Task { await recorder.start(settings: settings, meeting: calendar.meetingForRecording()) }
            }
        } label: {
            Label(recorder.isActive ? "Stop" : "Start Transcribing",
                  systemImage: recorder.isActive ? "stop.fill" : "record.circle")
                .font(.headline)
                .frame(minWidth: 150)
        }
        .buttonStyle(.glassProminent)
        .tint(recorder.isActive ? .red : .accentColor)
        .controlSize(.large)
        .disabled(session.status == .preparing || session.status == .stopping)
        .keyboardShortcut(.space, modifiers: [.command, .shift])
    }
}

private struct StatusPill: View {
    let status: RecordingStatus

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.callout.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: .capsule)
    }

    private var label: String {
        switch status {
        case .idle: "Ready"
        case .preparing: "Starting…"
        case .recording: "Recording"
        case .stopping: "Saving…"
        case .failed: "Error"
        }
    }

    private var color: Color {
        switch status {
        case .recording: .red
        case .preparing, .stopping: .orange
        case .failed: .red
        case .idle: .green
        }
    }
}

private struct Banner: View {
    let text: String
    let symbol: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}
