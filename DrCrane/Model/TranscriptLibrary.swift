import Foundation
import Observation

struct TranscriptFile: Identifiable, Equatable {
    let url: URL
    let date: Date
    var id: URL { url }
    var title: String { url.deletingPathExtension().lastPathComponent }
}

/// The newest transcripts Dr. Crane has written to the save folder.
@MainActor
@Observable
final class TranscriptLibrary {
    static let limit = 5

    private(set) var recent: [TranscriptFile] = []

    /// Matches names Dr. Crane generates: "2026-10-21 14.00 Title.md" and "Call 2026-10-21 14.00.md".
    private static let namePattern = #"^(Call )?\d{4}-\d{2}-\d{2} \d{2}\.\d{2}"#

    func refresh(folder: URL?) {
        guard let folder else {
            recent = []
            return
        }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }

        let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey]
        // Transcripts live in year/month/week subfolders, so look through the whole tree.
        var urls: [URL] = []
        if let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let url as URL in enumerator { urls.append(url) }
        }

        recent = urls
            .filter { $0.pathExtension.lowercased() == "md"
                && $0.lastPathComponent.range(of: Self.namePattern, options: .regularExpression) != nil }
            .compactMap { url -> TranscriptFile? in
                let values = try? url.resourceValues(forKeys: Set(keys))
                guard let date = values?.creationDate ?? values?.contentModificationDate else { return nil }
                return TranscriptFile(url: url, date: date)
            }
            .sorted { $0.date > $1.date }
            .prefix(Self.limit)
            .map { $0 }
    }
}
