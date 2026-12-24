import Foundation
import Observation

enum Speaker: String, CaseIterable, Sendable {
    case you = "You"
    case call = "Call"
}

struct Utterance: Identifiable, Sendable {
    let id = UUID()
    let speaker: Speaker
    let text: String
    let timestamp: Date
}

enum RecordingStatus: Equatable {
    case idle
    case preparing
    case recording
    case stopping
    case failed(String)
}

/// Whether the other side of the call (system audio) is being heard.
enum CallAudioStatus: Equatable {
    case off
    case active
    case quiet
    case unavailable(String)
}

@MainActor
@Observable
final class CallSession {
    var callAudio: CallAudioStatus = .off
    var status: RecordingStatus = .idle
    var utterances: [Utterance] = []
    var partials: [Speaker: String] = [:]
    var startedAt: Date?
    var fileURL: URL?
    var notice: String?
    var meetingTitle: String?

    /// Inserts in time order (held lines can arrive slightly out of order).
    func add(_ utterance: Utterance) {
        let index = utterances.lastIndex { $0.timestamp <= utterance.timestamp }.map { $0 + 1 } ?? 0
        utterances.insert(utterance, at: index)
    }

    func reset() {
        callAudio = .off
        meetingTitle = nil
        utterances = []
        partials = [:]
        startedAt = nil
        fileURL = nil
        notice = nil
    }
}
