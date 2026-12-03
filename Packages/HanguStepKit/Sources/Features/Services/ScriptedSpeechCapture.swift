import Domain
import Foundation

/// Stands in for the microphone and the recogniser in UI tests and previews: it "records"
/// for a fixed time and returns a fixed transcript. Never used in a learner's build.
public actor ScriptedSpeechCapture: SpeechRecorder, SpeechTranscriber {
    private let transcript: String
    private let seconds: Double
    private var active: SpeakingTaskID?
    private var kept: Set<SpeakingTaskID> = []

    public init(transcript: String, seconds: Double = 18) {
        self.transcript = transcript
        self.seconds = seconds
    }

    public func requestPermission() async -> Bool { true }
    public func start(taskID: SpeakingTaskID, maxSeconds: Int) async throws { active = taskID }
    public func stop() async throws -> SpeakingRecording {
        guard let taskID = active else { throw SpeechCaptureError.notRecording }
        active = nil
        kept.insert(taskID)
        return SpeakingRecording(url: URL(fileURLWithPath: "/dev/null"), seconds: seconds)
    }
    public func cancel() async { active = nil }
    /// There is no real file to play back.
    public func recording(for taskID: SpeakingTaskID) async -> URL? { nil }
    public func deleteAll() async throws -> Int {
        defer { kept.removeAll() }
        return kept.count
    }

    public func availability() async -> TranscriptionAvailability { .available }
    public func requestPermission() async -> TranscriptionAvailability { .available }
    public func transcribe(_ recording: URL) async throws -> SpeechTranscript { SpeechTranscript(text: transcript) }
}
