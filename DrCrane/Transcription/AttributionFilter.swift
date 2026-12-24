import Foundation

/// Fixes speaker attribution when the other person's voice leaks into your microphone
/// (speakers instead of headphones). The call-audio feed is clean, so when a "You" line is
/// mostly made of words that also appeared in the "Call" feed around the same time, it's
/// Pat coming out of your speakers — we drop it and keep the "Call" version.
///
/// While active, lines are held for a few seconds so both feeds can be compared and then
/// written in time order.
final class AttributionFilter: @unchecked Sendable {
    typealias Commit = @Sendable (Speaker, String, Date) -> Void

    private struct Item {
        let speaker: Speaker
        let text: String
        let date: Date
    }

    private let queue = DispatchQueue(label: "drcrane.attribution")
    private let commit: Commit
    private var timer: DispatchSourceTimer?
    private var dedupe = false
    private var pending: [Item] = []
    private var recentCall: [Item] = []

    /// How long lines are held before being committed.
    private let holdTime: TimeInterval = 6
    /// How far apart (in seconds) a "You" line and a "Call" line can be and still be the same speech.
    private let matchWindow: TimeInterval = 8
    private let echoThreshold = 0.6

    init(commit: @escaping Commit) {
        self.commit = commit
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in self?.process(force: false) }
        timer.resume()
        self.timer = timer
    }

    /// Turn echo handling on once call audio is actually being captured.
    func setDedupe(_ enabled: Bool) {
        queue.async { self.dedupe = enabled }
    }

    func submit(_ speaker: Speaker, _ text: String, at date: Date) {
        queue.async {
            guard self.dedupe else {
                self.commit(speaker, text, date)
                return
            }
            let item = Item(speaker: speaker, text: text, date: date)
            self.pending.append(item)
            if speaker == .call { self.recentCall.append(item) }
        }
    }

    /// Commits everything still held. Call after the transcribers have finished.
    func finish() {
        queue.sync {
            process(force: true)
            timer?.cancel()
            timer = nil
        }
    }

    private func process(force: Bool) {
        let cutoff = Date().addingTimeInterval(-holdTime)
        let ready = pending.filter { force || $0.date <= cutoff }.sorted { $0.date < $1.date }
        guard !ready.isEmpty else { return }
        pending = pending.filter { !force && $0.date > cutoff }

        for item in ready {
            if item.speaker == .you, isEcho(item) { continue }
            commit(item.speaker, item.text, item.date)
        }
        let stale = Date().addingTimeInterval(-60)
        recentCall.removeAll { $0.date < stale }
    }

    private func isEcho(_ item: Item) -> Bool {
        let mine = Set(Self.contentWords(item.text))
        guard mine.count >= 3 else { return false }
        var heard = Set<String>()
        for call in recentCall where abs(call.date.timeIntervalSince(item.date)) <= matchWindow {
            heard.formUnion(Self.contentWords(call.text))
        }
        guard !heard.isEmpty else { return false }
        return Double(mine.intersection(heard).count) / Double(mine.count) >= echoThreshold
    }

    private static let fillers: Set<String> = [
        "the", "and", "that", "this", "with", "have", "just", "like", "you", "know", "for", "are", "but",
        "not", "was", "they", "its", "what", "from", "about", "there", "would", "your", "can", "all", "out",
        "get", "got", "one", "yeah", "okay", "right", "well", "really", "think", "going", "very", "uh", "um",
    ]

    private static func contentWords(_ text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            .map(String.init)
            .filter { $0.count >= 3 && !fillers.contains($0) }
    }
}
