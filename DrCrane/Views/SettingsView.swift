import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(CalendarService.self) private var calendar
    @State private var draft = GoogleCredentials()

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("Transcripts") {
                LabeledContent("Save folder") {
                    HStack {
                        Text(settings.outputFolder?.path ?? "Not set")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…") { settings.chooseOutputFolder() }
                    }
                }
            }
            Section("Capture") {
                Toggle("Organize transcripts into year / month / week folders", isOn: $settings.organizeByDate)
                Toggle("Transcribe call audio (what your Mac plays)", isOn: $settings.captureSystemAudio)
                Toggle("Stop automatically when the call ends (after a minute of silence)",
                       isOn: $settings.autoStopOnCallEnd)
                Toggle("I've confirmed everyone on my calls knows they're being transcribed",
                       isOn: $settings.hasAcknowledgedConsent)
            }
            Section("Google Calendar") {
                TextField("Client ID", text: $draft.clientID)
                    .textContentType(.none)
                SecureField("Client secret", text: $draft.clientSecret)
                HStack {
                    Button("Import JSON…") { importCredentials() }
                    Button("Save") { calendar.saveCredentials(draft) }
                        .disabled(!draft.isComplete || draft == calendar.credentials)
                    Spacer()
                    switch calendar.access {
                    case .notConfigured:
                        Text("Add your OAuth client above").foregroundStyle(.secondary)
                    case .signedOut:
                        if calendar.isWorking {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Sign in with Google") { Task { await calendar.signIn() } }
                                .disabled(draft != calendar.credentials)
                        }
                    case .signedIn:
                        Text("Connected").foregroundStyle(.secondary)
                        Button("Sign out") { Task { await calendar.signOut() } }
                    }
                }
                if let error = calendar.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                }
                Text("Create a free OAuth client (type “Desktop app”) with the Google Calendar API enabled in Google Cloud Console. Dr. Crane only requests read-only calendar access.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link("Open Google Cloud Credentials",
                     destination: URL(string: "https://console.cloud.google.com/apis/credentials")!)
                    .font(.caption)
            }
            Section("Permissions") {
                Button("Open Microphone Settings") { open("Privacy_Microphone") }
                Button("Open Screen & System Audio Recording Settings") { open("Privacy_ScreenCapture") }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 640)
        .onAppear { draft = calendar.credentials }
    }

    private func importCredentials() {
        let panel = NSOpenPanel()
        panel.title = "Choose the client_secret JSON from Google Cloud Console"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url),
              let imported = GoogleCredentials.fromGoogleJSON(data) else { return }
        draft = imported
        calendar.saveCredentials(imported)
    }

    private func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
