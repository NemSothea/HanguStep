import Foundation

/// A finished recording of one spoken answer. The file stays on the device (ADR-014).
public struct SpeakingRecording: Hashable, Sendable {
    public let url: URL
    public let seconds: Double

    public init(url: URL, seconds: Double) {
        self.url = url
        self.seconds = seconds
    }
}

public enum SpeechCaptureError: Error, Equatable, Sendable {
    case notRecording
    /// The recording is too short to hold an answer.
    case nothingRecorded
    case recordingFailed(String)
    /// The recogniser heard no words.
    case noSpeechRecognised
    case transcriptionFailed(String)
}

extension SpeechCaptureError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notRecording: return "No recording is in progress."
        case .nothingRecorded: return "Nothing was recorded. Try again."
        case let .recordingFailed(detail): return "Recording failed: \(detail)"
        case .noSpeechRecognised: return "No Korean speech was recognised in the recording."
        case let .transcriptionFailed(detail): return "The recording could not be turned into text: \(detail)"
        }
    }
}

/// Records the learner's answer with the microphone. Implemented in the feature layer
/// so view models and tests never touch AVFoundation.
public protocol SpeechRecorder: Sendable {
    /// Asks for microphone access the first time; afterwards returns the stored answer.
    func requestPermission() async -> Bool
    func start(taskID: SpeakingTaskID, maxSeconds: Int) async throws
    /// Ends the recording and keeps it as the latest one for its task.
    func stop() async throws -> SpeakingRecording
    /// Ends a recording without keeping it.
    func cancel() async
    /// The latest kept recording for a task, when there is one.
    func recording(for taskID: SpeakingTaskID) async -> URL?
    /// Removes every kept recording and returns how many were removed.
    func deleteAll() async throws -> Int
}

/// Whether a recording can be turned into text on this device.
public enum TranscriptionAvailability: Equatable, Sendable {
    case available
    /// The learner has not been asked yet.
    case notDetermined
    case denied
    /// No on-device Korean recognition here. Server recognition is never used (ADR-014).
    case unsupported
}

/// One piece of recognised speech with the recogniser's own confidence (0...1; 0 means not reported).
public struct RecognisedSegment: Hashable, Sendable {
    public let text: String
    public let confidence: Double

    public init(text: String, confidence: Double) {
        self.text = text
        self.confidence = confidence
    }
}

/// The recognised text and the parts of it the recogniser was unsure about.
public struct SpeechTranscript: Hashable, Sendable {
    public let text: String
    /// As they appear in `text`, in spoken order, without duplicates. Nil when the
    /// recogniser reported no confidence, which is different from "nothing was unclear".
    public let unclearPhrases: [String]?

    public init(text: String, unclearPhrases: [String]? = nil) {
        self.text = text
        self.unclearPhrases = unclearPhrases
    }
}

/// Which recognised parts count as unclear (ADR-014 amendment 3). Measured on an
/// iPhone 13, on-device ko-KR: correctly heard words scored 0.43-0.86, badly misheard
/// parts 0.01-0.25. Some misheard words still score high, so this finds only the worst.
public enum SpeechClarity {
    public static let threshold = 0.3

    public static func unclearPhrases(in segments: [RecognisedSegment]) -> [String]? {
        // No segment with a confidence means the recogniser reported none: not measured.
        guard segments.contains(where: { $0.confidence > 0 }) else { return nil }
        var seen: Set<String> = []
        return segments.compactMap { segment in
            guard segment.confidence > 0, segment.confidence < threshold else { return nil }
            let phrase = segment.text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard !phrase.isEmpty, seen.insert(phrase).inserted else { return nil }
            return phrase
        }
    }
}

/// Turns a recording into Korean text, on the device only.
public protocol SpeechTranscriber: Sendable {
    func availability() async -> TranscriptionAvailability
    /// Asks for speech-recognition access when undetermined, then reports availability.
    func requestPermission() async -> TranscriptionAvailability
    func transcribe(_ recording: URL) async throws -> SpeechTranscript
}

/// Capture not wired (tests, previews): the microphone is always refused.
public struct NoSpeechCapture: SpeechRecorder, SpeechTranscriber {
    public init() {}
    public func requestPermission() async -> Bool { false }
    public func start(taskID: SpeakingTaskID, maxSeconds: Int) async throws { throw SpeechCaptureError.recordingFailed("not available") }
    public func stop() async throws -> SpeakingRecording { throw SpeechCaptureError.notRecording }
    public func cancel() async {}
    public func recording(for taskID: SpeakingTaskID) async -> URL? { nil }
    public func deleteAll() async throws -> Int { 0 }
    public func availability() async -> TranscriptionAvailability { .unsupported }
    public func requestPermission() async -> TranscriptionAvailability { .unsupported }
    public func transcribe(_ recording: URL) async throws -> SpeechTranscript { throw SpeechCaptureError.transcriptionFailed("not available") }
}
