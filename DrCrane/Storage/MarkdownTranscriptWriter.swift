import Foundation

/// Appends a call transcript to a Markdown file as it happens, so nothing is lost if the app quits.
final class MarkdownTranscriptWriter: @unchecked Sendable {
    let fileURL: URL
    private let handle: FileHandle
    private let startedAt: Date
    private let lock = NSLock()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// `meeting` names the file ("2026-10-21 14.00 Weekly Sync.md"); without one it's "Call 2026-10-21 14.00.md".
    /// With `organizeByDate`, files go in `<folder>/<year>/<MM Month>/<Week N (range)>/`.
    init(folder: URL, startedAt: Date, meeting: Meeting? = nil, organizeByDate: Bool = true) throws {
        self.startedAt = startedAt
        let directory = organizeByDate ? Self.dateDirectory(in: folder, for: startedAt) : folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let stampFormatter = DateFormatter()
        stampFormatter.dateFormat = "yyyy-MM-dd HH.mm"
        let stamp = stampFormatter.string(from: startedAt)
        let baseName = meeting.map { "\(stamp) \(Self.sanitized($0.title))" } ?? "Call \(stamp)"

        var url = directory.appendingPathComponent("\(baseName).md")
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(baseName) (\(counter)).md")
            counter += 1
        }
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        self.fileURL = url
        self.handle = try FileHandle(forWritingTo: url)

        let titleFormatter = DateFormatter()
        titleFormatter.dateStyle = .full
        titleFormatter.timeStyle = .short
        var header = "# \(meeting?.title ?? "Call transcript")\n\n"
        header += "- **Started:** \(titleFormatter.string(from: startedAt))\n"
        if let meeting {
            let scheduled = DateIntervalFormatter()
            scheduled.dateStyle = .none
            scheduled.timeStyle = .short
            header += "- **Scheduled:** \(scheduled.string(from: meeting.start, to: meeting.end))\n"
        }
        header += "- **Source:** Dr. Crane (on-device transcription)\n\n---\n\n"
        write(header)
    }

    func append(speaker: Speaker, text: String, at date: Date) {
        write("**[\(Self.timeFormatter.string(from: date))] \(speaker.rawValue):** \(text)\n\n")
    }

    /// A visible warning inside the transcript itself (e.g. call audio wasn't captured).
    func appendNote(_ text: String) {
        write("> ⚠️ \(text)\n\n")
    }

    func close(endedAt: Date) {
        let minutes = Int(endedAt.timeIntervalSince(startedAt) / 60)
        write("---\n\n*Ended \(Self.timeFormatter.string(from: endedAt)) · \(minutes) min*\n")
        lock.lock()
        try? handle.close()
        lock.unlock()
    }

    private func write(_ string: String) {
        lock.lock()
        defer { lock.unlock() }
        if let data = string.data(using: .utf8) {
            try? handle.write(contentsOf: data)
        }
    }

    /// `<root>/2026/10 October/Week 43 (Oct 19-25)` — weeks run Monday to Sunday (ISO 8601),
    /// and names are fixed to English so folders don't change with the system language.
    private static func dateDirectory(in root: URL, for date: Date) -> URL {
        var calendar = Calendar(identifier: .iso8601)
        calendar.locale = Locale(identifier: "en_US_POSIX")

        let format = DateFormatter()
        format.calendar = calendar
        format.locale = calendar.locale

        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let week = calendar.component(.weekOfYear, from: date)

        format.dateFormat = "MMMM"
        let monthName = format.string(from: date)

        var weekLabel = "Week \(String(format: "%02d", week))"
        if let interval = calendar.dateInterval(of: .weekOfYear, for: date),
           let lastDay = calendar.date(byAdding: .day, value: -1, to: interval.end) {
            format.dateFormat = "MMM d"
            let first = format.string(from: interval.start)
            let sameMonth = calendar.component(.month, from: interval.start) == calendar.component(.month, from: lastDay)
            format.dateFormat = sameMonth ? "d" : "MMM d"
            weekLabel += " (\(first)-\(format.string(from: lastDay)))"
        }

        return root
            .appendingPathComponent(String(year), isDirectory: true)
            .appendingPathComponent("\(String(format: "%02d", month)) \(monthName)", isDirectory: true)
            .appendingPathComponent(weekLabel, isDirectory: true)
    }

    /// Makes a meeting title safe to use in a file name.
    private static func sanitized(_ title: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = title.components(separatedBy: illegal).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return String(cleaned.prefix(80)).trimmingCharacters(in: .whitespaces)
    }
}
