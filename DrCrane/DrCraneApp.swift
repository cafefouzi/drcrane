import SwiftUI

@main
struct DrCraneApp: App {
    @State private var settings = AppSettings()
    @State private var recorder = CallRecorder()
    @State private var calendar = CalendarService()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(settings)
                .environment(recorder)
                .environment(calendar)
        }
        .defaultSize(width: 620, height: 720)

        Settings {
            SettingsView()
                .environment(settings)
                .environment(calendar)
        }
    }
}
