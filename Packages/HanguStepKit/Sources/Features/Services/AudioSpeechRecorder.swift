import AVFoundation
import Domain
import Foundation

/// Records spoken answers with the microphone (ADR-014). One file per task, the latest
/// recording only, in a device-local folder that is excluded from backup and never synced.
public actor AudioSpeechRecorder: SpeechRecorder {
    private let directory: URL
    private var recorder: AVAudioRecorder?
    private var activeTask: SpeakingTaskID?

    /// - Parameter directory: where recordings are kept, for example `Application Support/HanguStep/Speaking`.
    public init(directory: URL) {
        self.directory = directory
    }

    public func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    public func start(taskID: SpeakingTaskID, maxSeconds: Int) async throws {
        discardActive()
        do {
            try prepareDirectory()
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            #endif
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 22_050,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 32_000,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
            ]
            let recorder = try AVAudioRecorder(url: temporaryURL(for: taskID), settings: settings)
            // The view model stops at the task's time; this is the backstop if it cannot.
            guard recorder.record(forDuration: TimeInterval(maxSeconds) + 1) else {
                throw SpeechCaptureError.recordingFailed("the microphone could not be started")
            }
            self.recorder = recorder
            activeTask = taskID
        } catch let error as SpeechCaptureError {
            releaseSession()
            throw error
        } catch {
            releaseSession()
            throw SpeechCaptureError.recordingFailed(error.localizedDescription)
        }
    }

    public func stop() async throws -> SpeakingRecording {
        guard let recorder, let taskID = activeTask else { throw SpeechCaptureError.notRecording }
        let temporary = recorder.url
        // `currentTime` is zero once stopped, so read the length from the file afterwards.
        recorder.stop()
        self.recorder = nil
        activeTask = nil
        releaseSession()
        let seconds = (try? AVAudioPlayer(contentsOf: temporary).duration) ?? 0
        guard seconds >= 0.5 else {
            try? FileManager.default.removeItem(at: temporary)
            throw SpeechCaptureError.nothingRecorded
        }
        let kept = keptURL(for: taskID)
        do {
            try? FileManager.default.removeItem(at: kept)
            try FileManager.default.moveItem(at: temporary, to: kept)
        } catch {
            throw SpeechCaptureError.recordingFailed(error.localizedDescription)
        }
        return SpeakingRecording(url: kept, seconds: seconds)
    }

    public func cancel() async {
        discardActive()
    }

    public func recording(for taskID: SpeakingTaskID) async -> URL? {
        let url = keptURL(for: taskID)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func deleteAll() async throws -> Int {
        discardActive()
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var removed = 0
        for file in files where file.pathExtension == "m4a" {
            try FileManager.default.removeItem(at: file)
            if !file.lastPathComponent.hasSuffix(Self.temporarySuffix) { removed += 1 }
        }
        return removed
    }

    // MARK: Files

    private static let temporarySuffix = ".recording.m4a"

    private func keptURL(for taskID: SpeakingTaskID) -> URL {
        directory.appendingPathComponent("\(taskID.rawValue).m4a")
    }

    private func temporaryURL(for taskID: SpeakingTaskID) -> URL {
        directory.appendingPathComponent(taskID.rawValue + Self.temporarySuffix)
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    private func discardActive() {
        guard let recorder else { return }
        let temporary = recorder.url
        recorder.stop()
        self.recorder = nil
        activeTask = nil
        try? FileManager.default.removeItem(at: temporary)
        releaseSession()
    }

    /// Hands the audio session back so listening playback and other apps resume normally.
    private func releaseSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        #endif
    }
}
