import Domain
@testable import Persistence
import XCTest

/// Opens learner store fixtures written by earlier model versions with the current model.
/// Add a fixture whenever a model version ships (see DATABASE_SCHEMA.md §7).
final class MigrationTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hangustep-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testOnDiskStoresOpenAndPersistAcrossRelaunch() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = try PersistenceController(mode: .onDisk(directory: directory))
        try await CoreDataBookmarkRepository(controller: first).add(
            Bookmark(id: BookmarkID("b1"), target: .vocabulary(VocabularyID("vocab.sample.0001")), createdAt: Date())
        )
        _ = try await CoreDataContentStore(controller: first).apply(SampleContent.package)

        let second = try PersistenceController(mode: .onDisk(directory: directory))
        let bookmarks = try await CoreDataBookmarkRepository(controller: second).all()
        XCTAssertEqual(bookmarks.map(\.id.rawValue), ["b1"])
        let version = try await CoreDataContentStore(controller: second).installedContentVersion()
        XCTAssertEqual(version, SampleContent.version)
    }

    func testLearnerFixtureV1OpensWithCurrentModel() async throws {
        guard let fixture = Bundle.module.url(forResource: "Learner-v1", withExtension: "sqlite", subdirectory: "Fixtures") else {
            return XCTFail("missing fixture Learner-v1.sqlite")
        }
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.copyItem(at: fixture, to: directory.appendingPathComponent("Learner.sqlite"))

        let controller = try PersistenceController(mode: .onDisk(directory: directory))
        let bookmarks = try await CoreDataBookmarkRepository(controller: controller).all()
        XCTAssertEqual(bookmarks.map(\.id.rawValue), ["fixture-bookmark"])
        let settings = try await CoreDataLearnerSettingsRepository(controller: controller).load()
        XCTAssertEqual(settings.dailyGoal, 25)
        let session = try await CoreDataStudySessionRepository(controller: controller).session(id: StudySessionID("fixture-session"))
        XCTAssertEqual(session?.questionIDs.map(\.rawValue), ["question.sample.0001", "question.sample.0002"])
        // v2 added CDWritingAttempt (ADR-012): usable straight after migrating a v1 store.
        let writing = CoreDataWritingAttemptRepository(controller: controller)
        try await writing.save(WritingAttempt(taskID: WritingTaskID("w.54.001"), text: "마이그레이션 후", createdAt: .now))
        let saved = try await writing.allAttempts()
        XCTAssertEqual(saved.count, 1)
        try await assertSpeakingAttemptsWork(in: controller)
    }

    func testLearnerFixtureV2OpensWithCurrentModel() async throws {
        guard let fixture = Bundle.module.url(forResource: "Learner-v2", withExtension: "sqlite", subdirectory: "Fixtures") else {
            return XCTFail("missing fixture Learner-v2.sqlite")
        }
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.copyItem(at: fixture, to: directory.appendingPathComponent("Learner.sqlite"))

        let controller = try PersistenceController(mode: .onDisk(directory: directory))
        let bookmarks = try await CoreDataBookmarkRepository(controller: controller).all()
        XCTAssertEqual(bookmarks.map(\.id.rawValue), ["fixture-bookmark"])
        let attempts = try await CoreDataWritingAttemptRepository(controller: controller).attempts(for: WritingTaskID("w.53.001"))
        XCTAssertEqual(attempts.map(\.text), ["fixture 답안"])
        XCTAssertEqual(attempts.first?.feedback?.estimatedScore, 20)
        try await assertSpeakingAttemptsWork(in: controller)
    }

    func testLearnerFixtureV3OpensWithCurrentModel() async throws {
        guard let fixture = Bundle.module.url(forResource: "Learner-v3", withExtension: "sqlite", subdirectory: "Fixtures") else {
            return XCTFail("missing fixture Learner-v3.sqlite")
        }
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.copyItem(at: fixture, to: directory.appendingPathComponent("Learner.sqlite"))

        let controller = try PersistenceController(mode: .onDisk(directory: directory))
        let bookmarks = try await CoreDataBookmarkRepository(controller: controller).all()
        XCTAssertEqual(bookmarks.map(\.id.rawValue), ["fixture-bookmark"])
        let writing = try await CoreDataWritingAttemptRepository(controller: controller).allAttempts()
        XCTAssertEqual(writing.map(\.text), ["fixture 답안"])
        let speaking = try await CoreDataSpeakingAttemptRepository(controller: controller).attempts(for: SpeakingTaskID("s.3.001"))
        XCTAssertEqual(speaking.map(\.transcript), ["fixture 발화"])
        XCTAssertEqual(speaking.first?.transcriptEdited, true)
        XCTAssertEqual(speaking.first?.speakingSeconds, 24.5)
        XCTAssertEqual(speaking.first?.feedback?.verdict, .atTarget)
    }

    /// v3 added CDSpeakingAttempt (ADR-014): usable straight after migrating an older store.
    private func assertSpeakingAttemptsWork(in controller: PersistenceController, file: StaticString = #filePath, line: UInt = #line) async throws {
        let speaking = CoreDataSpeakingAttemptRepository(controller: controller)
        let before = try await speaking.allAttempts()
        XCTAssertEqual(before, [], "an older store has no speaking attempts", file: file, line: line)
        try await speaking.save(SpeakingAttempt(taskID: SpeakingTaskID("s.4.001"), transcript: "마이그레이션 후", speakingSeconds: 12, createdAt: .now))
        let after = try await speaking.allAttempts()
        XCTAssertEqual(after.map(\.transcript), ["마이그레이션 후"], file: file, line: line)
    }
}
