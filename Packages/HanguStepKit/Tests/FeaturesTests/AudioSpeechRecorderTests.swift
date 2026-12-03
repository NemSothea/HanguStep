import Domain
@testable import Features
import XCTest

/// File handling only: the microphone itself is checked by hand on devices (ADR-014).
final class AudioSpeechRecorderTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("speaking-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testDeleteAllRemovesRecordingsAndReportsTheCount() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["s.3.001.m4a", "s.4.002.m4a", "s.4.003.recording.m4a", "notes.txt"] {
            try Data("x".utf8).write(to: directory.appendingPathComponent(name))
        }
        let recorder = AudioSpeechRecorder(directory: directory)
        let kept = await recorder.recording(for: SpeakingTaskID("s.3.001"))
        XCTAssertEqual(kept?.lastPathComponent, "s.3.001.m4a")
        let missing = await recorder.recording(for: SpeakingTaskID("s.3.009"))
        XCTAssertNil(missing)

        let removed = try await recorder.deleteAll()
        XCTAssertEqual(removed, 2, "an unfinished recording is removed but not counted")
        let left = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(left, ["notes.txt"], "only audio is touched")
        let after = await recorder.recording(for: SpeakingTaskID("s.3.001"))
        XCTAssertNil(after)
    }

    func testAMissingFolderIsNotAnErrorAndStopWithoutStartIsRefused() async throws {
        let recorder = AudioSpeechRecorder(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let removed = try await recorder.deleteAll()
        XCTAssertEqual(removed, 0)
        do {
            _ = try await recorder.stop()
            XCTFail("stopped without a recording")
        } catch let error as SpeechCaptureError {
            XCTAssertEqual(error, .notRecording)
        }
    }
}
