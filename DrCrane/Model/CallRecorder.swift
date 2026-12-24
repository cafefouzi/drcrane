import Foundation
import AVFoundation
import Observation

/// Remembers when call-audio buffers last arrived (written from the capture queue).
private final class ActivityMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Date?

    func ping() {
        lock.lock()
        last = Date()
        lock.unlock()
    }

    var lastPing: Date? {
        lock.lock()
        defer { lock.unlock() }
        return last
    }

    private var sound: Date?

    /// Records the time of the last buffer loud enough to be speech or call audio (either source).
    func hear(_ buffer: AVAudioPCMBuffer) {
        guard buffer.isAudible else { return }
        lock.lock()
        sound = Date()
        lock.unlock()
    }

    var lastSound: Date? {
        lock.lock()
        defer { lock.unlock() }
        return sound
    }
}

private extension AVAudioPCMBuffer {
    /// RMS above roughly -42 dB. Buffers without float data count as audible, so we never stop by mistake.
    var isAudible: Bool {
        guard let data = floatChannelData, frameLength > 0 else { return true }
        var sum: Float = 0
        for channel in 0..<Int(format.channelCount) {
            for i in 0..<Int(frameLength) { sum += data[channel][i] * data[channel][i] }
        }
        let rms = (sum / Float(frameLength * format.channelCount)).squareRoot()
        return rms > 0.008
    }
}

/// Coordinates permissions, audio capture, transcription and the Markdown file for one call.
@MainActor
@Observable
final class CallRecorder {
    let session = CallSession()

    private var mic: MicrophoneCapture?
    private var system: SystemAudioCapture?
    private var transcribers: [LiveTranscriber] = []
    private var writer: MarkdownTranscriptWriter?
    private var filter: AttributionFilter?
    private var scopedFolder: URL?
    private var watchdog: Task<Void, Never>?
    private let callActivity = ActivityMonitor()
    private let soundActivity = ActivityMonitor()
    private var autoStopAfter: TimeInterval?

    /// How long both the microphone and the call must be silent before the call counts as over.
    private static let silenceTimeout: TimeInterval = 60

    var isActive: Bool {
        switch session.status {
        case .preparing, .recording, .stopping: return true
        case .idle, .failed: return false
        }
    }

    func start(settings: AppSettings, meeting: Meeting? = nil) async {
        guard !isActive else { return }
        guard let folder = settings.outputFolder else {
            session.status = .failed("Choose a folder for your transcripts first.")
            return
        }

        session.reset()
        session.status = .preparing
        autoStopAfter = settings.autoStopOnCallEnd ? Self.silenceTimeout : nil

        guard folder.startAccessingSecurityScopedResource() else {
            session.status = .failed("Dr. Crane can't access that folder anymore. Please choose it again.")
            return
        }
        scopedFolder = folder

        do {
            guard await MicrophoneCapture.requestAccess() else {
                throw RecorderError.microphoneDenied
            }

            let locale = Locale.current
            try await LiveTranscriber.ensureModel(for: locale)

            let startedAt = Date()
            let writer = try MarkdownTranscriptWriter(folder: folder, startedAt: startedAt, meeting: meeting,
                                                      organizeByDate: settings.organizeByDate)
            self.writer = writer
            session.startedAt = startedAt
            session.meetingTitle = meeting?.title
            session.fileURL = writer.fileURL

            // Lines pass through the filter, which drops "You" lines that are really the other
            // person's voice leaking into the microphone, then land in the file and the UI.
            let filter = AttributionFilter { [weak self] speaker, text, date in
                writer.append(speaker: speaker, text: text, at: date)
                Task { @MainActor in
                    self?.session.add(Utterance(speaker: speaker, text: text, timestamp: date))
                }
            }
            self.filter = filter

            let onPartial: @Sendable (Speaker, String) -> Void = { [weak self] speaker, text in
                Task { @MainActor in
                    self?.session.partials[speaker] = text.isEmpty ? nil : text
                }
            }
            let onFinal: @Sendable (Speaker, String) -> Void = { speaker, text in
                filter.submit(speaker, text, at: Date())
            }

            let you = try await LiveTranscriber(speaker: .you, locale: locale,
                                                onPartial: onPartial, onFinal: onFinal)
            transcribers = [you]

            let sound = soundActivity
            let mic = MicrophoneCapture { buffer in
                sound.hear(buffer)
                you.append(buffer)
            }
            try mic.start()
            self.mic = mic

            if settings.captureSystemAudio {
                await startSystemAudio(locale: locale, onPartial: onPartial, onFinal: onFinal)
            }

            session.status = .recording
            startWatchdog()
        } catch {
            await teardown()
            session.status = .failed(error.localizedDescription)
        }
    }

    private func startSystemAudio(locale: Locale,
                                  onPartial: @escaping @Sendable (Speaker, String) -> Void,
                                  onFinal: @escaping @Sendable (Speaker, String) -> Void) async {
        guard SystemAudioCapture.requestAccess() else {
            callAudioUnavailable(SystemAudioError.permissionDenied.localizedDescription)
            return
        }
        do {
            let call = try await LiveTranscriber(speaker: .call, locale: locale,
                                                 onPartial: onPartial, onFinal: onFinal)
            let activity = callActivity
            let sound = soundActivity
            let capture = SystemAudioCapture(
                onBuffer: { buffer in
                    activity.ping()
                    sound.hear(buffer)
                    call.append(buffer)
                },
                onStop: { [weak self] error in
                    Task { @MainActor in
                        self?.callAudioUnavailable("Call audio capture stopped: \(error.localizedDescription)")
                    }
                })
            try await capture.start()
            transcribers.append(call)
            system = capture
            session.callAudio = .quiet
            filter?.setDedupe(true)
        } catch {
            callAudioUnavailable(error.localizedDescription)
        }
    }

    /// Keep recording the microphone, but make it obvious — on screen and in the file — that
    /// the other side isn't being heard, so nobody mistakes "You" for everyone.
    private func callAudioUnavailable(_ message: String) {
        session.callAudio = .unavailable(message)
        writer?.appendNote("Call audio was not captured, so everything heard by the microphone is labeled “You”. \(message)")
    }

    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { continue }
                if await self.stopIfCallEnded() { return }
                guard self.system != nil else { continue }
                let last = self.callActivity.lastPing ?? self.session.startedAt ?? Date()
                self.session.callAudio = Date().timeIntervalSince(last) < 6 ? .active : .quiet
            }
        }
    }

    /// Ends the recording once nothing has been heard from either side for `silenceTimeout`,
    /// but only after some sound was heard, so a call that hasn't started yet isn't cut off.
    private func stopIfCallEnded() async -> Bool {
        guard let timeout = autoStopAfter, session.status == .recording,
              let lastSound = soundActivity.lastSound,
              Date().timeIntervalSince(lastSound) >= timeout else { return false }
        session.notice = "Call ended — transcription stopped automatically."
        writer?.appendNote("Call ended (no audio for \(Int(timeout)) seconds); recording stopped automatically.")
        await stop()
        return true
    }

    func stop() async {
        guard session.status == .recording || session.status == .preparing else { return }
        session.status = .stopping
        await teardown()
        session.partials = [:]
        if case .unavailable = session.callAudio {} else { session.callAudio = .off }
        session.status = .idle
    }

    private func teardown() async {
        watchdog?.cancel()
        watchdog = nil
        mic?.stop()
        mic = nil
        await system?.stop()
        system = nil
        for transcriber in transcribers { await transcriber.finish() }
        transcribers = []
        filter?.finish()
        filter = nil
        writer?.close(endedAt: Date())
        writer = nil
        scopedFolder?.stopAccessingSecurityScopedResource()
        scopedFolder = nil
    }
}

enum RecorderError: LocalizedError {
    case microphoneDenied

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "Microphone access was denied. Enable Dr. Crane under System Settings → Privacy & Security → Microphone."
        }
    }
}
