import Foundation
import Speech
import AVFoundation

/// One real-time, on-device transcription pipeline (SpeechAnalyzer) for a single audio source.
/// Feed it buffers with `append`; it reports partial and final text through the callbacks.
final class LiveTranscriber: @unchecked Sendable {
    let speaker: Speaker
    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let converter: AudioFormatConverter
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private var resultsTask: Task<Void, Never>?

    static func transcriber(for locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale,
                          transcriptionOptions: [],
                          reportingOptions: [.volatileResults],
                          attributeOptions: [])
    }

    /// Downloads the on-device speech model for `locale` if it isn't installed yet.
    static func ensureModel(for locale: Locale) async throws {
        let module = transcriber(for: locale)
        if let request = try await AssetInstallationRequestWrapper.request(for: module) {
            try await request.downloadAndInstall()
        }
    }

    init(speaker: Speaker,
         locale: Locale,
         onPartial: @escaping @Sendable (Speaker, String) -> Void,
         onFinal: @escaping @Sendable (Speaker, String) -> Void) async throws {
        self.speaker = speaker
        let transcriber = Self.transcriber(for: locale)
        self.transcriber = transcriber
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer

        let context = AnalysisContext()
        context.contextualStrings[.general] = NameVocabulary.terms
        try await analyzer.setContext(context)

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriberError.unsupportedLocale(locale.identifier)
        }
        self.converter = AudioFormatConverter(outputFormat: format)

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        self.input = continuation
        try await analyzer.start(inputSequence: stream)

        resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    let text = NameVocabulary.correct(String(result.text.characters)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if result.isFinal {
                        if !text.isEmpty { onFinal(speaker, text) }
                        onPartial(speaker, "")
                    } else {
                        onPartial(speaker, text)
                    }
                }
            } catch {
                NSLog("Transcription results ended: \(error)")
            }
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let converted = converter.convert(buffer) else {
            NSLog("Dr. Crane: dropped an unconvertible \(speaker.rawValue) audio buffer")
            return
        }
        input.yield(AnalyzerInput(buffer: converted))
    }

    func finish() async {
        input.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
    }
}

enum TranscriberError: LocalizedError {
    case unsupportedLocale(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedLocale(let id): return "On-device transcription isn't available for \(id)."
        }
    }
}

/// Thin wrapper so the asset-request call site reads clearly.
enum AssetInstallationRequestWrapper {
    static func request(for module: SpeechTranscriber) async throws -> AssetInstallationRequest? {
        try await AssetInventory.assetInstallationRequest(supporting: [module])
    }
}
