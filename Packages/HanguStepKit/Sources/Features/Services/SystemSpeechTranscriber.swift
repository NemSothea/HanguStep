import Domain
import Foundation
import Speech

/// Korean speech-to-text with `SFSpeechRecognizer`, on the device only (ADR-014).
/// When on-device Korean recognition is missing it reports `.unsupported` and makes no
/// request at all: there is no fallback to Apple's servers, so audio never leaves the device.
public struct SystemSpeechTranscriber: Domain.SpeechTranscriber {
    private static let locale = Locale(identifier: "ko-KR")

    public init() {}

    public func availability() async -> TranscriptionAvailability {
        Self.availability(for: SFSpeechRecognizer.authorizationStatus())
    }

    public func requestPermission() async -> TranscriptionAvailability {
        guard SFSpeechRecognizer.authorizationStatus() == .notDetermined else { return await availability() }
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        return Self.availability(for: status)
    }

    public func transcribe(_ recording: URL) async throws -> SpeechTranscript {
        guard await availability() == .available, let recognizer = SFSpeechRecognizer(locale: Self.locale) else {
            throw SpeechCaptureError.transcriptionFailed("on-device Korean recognition is not available")
        }
        let request = SFSpeechURLRecognitionRequest(url: recording)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        let once = Once()
        let transcript: SpeechTranscript = try await withCheckedThrowingContinuation { continuation in
            recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    let best = result.bestTranscription
                    let segments = best.segments.map { RecognisedSegment(text: $0.substring, confidence: Double($0.confidence)) }
                    let transcript = SpeechTranscript(text: best.formattedString, unclearPhrases: SpeechClarity.unclearPhrases(in: segments))
                    once.run { continuation.resume(returning: transcript) }
                } else if let error {
                    once.run { continuation.resume(throwing: SpeechCaptureError.transcriptionFailed(error.localizedDescription)) }
                }
            }
        }
        guard !transcript.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SpeechCaptureError.noSpeechRecognised }
        return transcript
    }

    static func availability(for status: SFSpeechRecognizerAuthorizationStatus) -> TranscriptionAvailability {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else { return .unsupported }
        switch status {
        case .authorized: return recognizer.isAvailable ? .available : .unsupported
        case .notDetermined: return .notDetermined
        case .denied, .restricted: return .denied
        @unknown default: return .denied
        }
    }

    /// The recogniser may call back more than once; a continuation must resume exactly once.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false

        func run(_ body: () -> Void) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            done = true
            body()
        }
    }
}
