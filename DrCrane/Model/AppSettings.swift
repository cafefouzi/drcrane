import Foundation
import AppKit
import Observation

/// User preferences. The output folder is stored as a security-scoped bookmark so
/// the sandboxed app can keep writing to it across launches.
@MainActor
@Observable
final class AppSettings {
    private static let bookmarkKey = "outputFolderBookmark"
    private static let consentKey = "hasAcknowledgedConsent"
    private static let systemAudioKey = "captureSystemAudio"
    private static let organizeKey = "organizeByDate"
    private static let autoStopKey = "autoStopOnCallEnd"

    private(set) var outputFolder: URL?

    var hasAcknowledgedConsent: Bool {
        didSet { UserDefaults.standard.set(hasAcknowledgedConsent, forKey: Self.consentKey) }
    }

    var captureSystemAudio: Bool {
        didSet { UserDefaults.standard.set(captureSystemAudio, forKey: Self.systemAudioKey) }
    }

    /// Save transcripts into year / month / week subfolders.
    var organizeByDate: Bool {
        didSet { UserDefaults.standard.set(organizeByDate, forKey: Self.organizeKey) }
    }

    /// Stop recording on its own once the call goes silent.
    var autoStopOnCallEnd: Bool {
        didSet { UserDefaults.standard.set(autoStopOnCallEnd, forKey: Self.autoStopKey) }
    }

    init() {
        let defaults = UserDefaults.standard
        organizeByDate = defaults.object(forKey: Self.organizeKey) as? Bool ?? true
        autoStopOnCallEnd = defaults.object(forKey: Self.autoStopKey) as? Bool ?? true
        hasAcknowledgedConsent = defaults.bool(forKey: Self.consentKey)
        captureSystemAudio = defaults.object(forKey: Self.systemAudioKey) as? Bool ?? true
        outputFolder = Self.resolveBookmark()
    }

    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder for your transcripts"
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try url.bookmarkData(options: .withSecurityScope,
                                            includingResourceValuesForKeys: nil,
                                            relativeTo: nil)
            UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
            outputFolder = url
        } catch {
            NSLog("Could not save folder bookmark: \(error)")
        }
    }

    private static func resolveBookmark() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data,
                                 options: .withSecurityScope,
                                 relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return nil }
        if stale,
           let fresh = try? url.bookmarkData(options: .withSecurityScope,
                                             includingResourceValuesForKeys: nil,
                                             relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
        return url
    }
}
