import AVFoundation
import ScreenCaptureKit
import CoreGraphics

enum SystemAudioError: LocalizedError {
    case permissionDenied
    case noDisplay

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen & System Audio Recording permission is needed to hear the other side of the call. Enable Dr. Crane in System Settings → Privacy & Security, then relaunch the app."
        case .noDisplay:
            return "No display was found to attach system audio capture to."
        }
    }
}

/// Captures everything the Mac is playing (Meet, Zoom, Teams, FaceTime, Calls on Mac…)
/// through ScreenCaptureKit. The app's own audio is excluded.
final class SystemAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "drcrane.system-audio")
    private let onBuffer: @Sendable (AVAudioPCMBuffer) -> Void
    private let onStop: @Sendable (Error) -> Void

    init(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
         onStop: @escaping @Sendable (Error) -> Void) {
        self.onBuffer = onBuffer
        self.onStop = onStop
    }

    static func requestAccess() -> Bool {
        CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
    }

    func start() async throws {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            NSLog("DrCrane: SCShareableContent failed: \(error) (preflight=\(CGPreflightScreenCaptureAccess()))")
            throw SystemAudioError.permissionDenied
        }
        guard let display = content.displays.first else { throw SystemAudioError.noDisplay }

        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        // Video is unused; keep it as cheap as possible.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid, let buffer = sampleBuffer.makePCMBuffer() else { return }
        onBuffer(buffer)
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStop(error)
    }
}
