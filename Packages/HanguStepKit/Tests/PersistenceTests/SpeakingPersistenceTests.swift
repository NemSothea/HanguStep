import CoreData
import Domain
@testable import Persistence
import XCTest

/// Speaking attempt storage (ADR-014). Migration from v1 and v2 is covered by MigrationTests.
final class SpeakingPersistenceTests: XCTestCase {
    private static let feedback = SpeakingFeedback(
        providerName: "Claude", language: .khmer,
        checks: [.init(name: "Pace", passed: nil, comment: "About 180 syllables per minute.")],
        criteria: [.init(name: "Language use", rating: .meets, comment: "Good connectives.")], verdict: .atTarget,
        corrections: [.init(original: "갔어요", suggestion: "갔습니다", reason: "Keep one register.")],
        improvedAnswer: "저는 주말에 보통 운동을 합니다.", summary: "Solid answer."
    )

    private func repositories() throws -> [any SpeakingAttemptRepository] {
        [CoreDataSpeakingAttemptRepository(controller: try PersistenceController(mode: .inMemory)), InMemorySpeakingAttemptRepository()]
    }

    func testAttemptRoundTripWithFeedbackAndUpdate() async throws {
        for repository in try repositories() {
            let task = SpeakingTaskID("s.3.001")
            var first = SpeakingAttempt(taskID: task, transcript: "첫 번째 답", speakingSeconds: 21.5, createdAt: Date(timeIntervalSince1970: 100))
            let second = SpeakingAttempt(taskID: task, transcript: "두 번째 답", transcriptEdited: true, speakingSeconds: 28, createdAt: Date(timeIntervalSince1970: 200))
            try await repository.save(first)
            try await repository.save(second)
            try await repository.save(SpeakingAttempt(taskID: SpeakingTaskID("s.4.001"), transcript: "다른 과제", speakingSeconds: 60, createdAt: Date(timeIntervalSince1970: 300)))

            first.feedback = Self.feedback
            first.transcript = "첫 번째 답 (수정)"
            first.transcriptEdited = true
            try await repository.save(first)

            let forTask = try await repository.attempts(for: task)
            XCTAssertEqual(forTask.map(\.transcript), ["두 번째 답", "첫 번째 답 (수정)"], "newest first, update did not duplicate")
            XCTAssertEqual(forTask.map(\.transcriptEdited), [true, true])
            XCTAssertEqual(forTask.map(\.speakingSeconds), [28, 21.5])
            XCTAssertEqual(forTask.last?.feedback, Self.feedback)
            XCTAssertNil(forTask.first?.feedback)
            let all = try await repository.allAttempts()
            XCTAssertEqual(all.map(\.taskID.rawValue), ["s.4.001", "s.3.001", "s.3.001"])
        }
    }

    func testRecentTopicsAreDistinctNewestFirstAndLimited() async throws {
        for repository in try repositories() {
            let order = ["s.3.001", "s.3.002", "s.3.001", "s.3.003", "s.3.004", "s.3.005", "s.3.006", "s.3.006"]
            for (index, id) in order.enumerated() {
                try await repository.save(SpeakingAttempt(taskID: SpeakingTaskID(id), transcript: "답", speakingSeconds: 10, createdAt: Date(timeIntervalSince1970: Double(index))))
            }
            let recent = try await repository.recentTaskIDs()
            XCTAssertEqual(recent.map(\.rawValue), ["s.3.006", "s.3.005", "s.3.004", "s.3.003", "s.3.001"])
            let two = try await repository.recentTaskIDs(limit: 2)
            XCTAssertEqual(two.map(\.rawValue), ["s.3.006", "s.3.005"])
        }
    }

    /// CloudKit mirroring needs every attribute optional or defaulted, no unique
    /// constraints and no required relationships; audio must never be modelled.
    func testEntityIsCloudKitCompatibleAndHoldsNoAudio() throws {
        let model = try PersistenceController.loadModel()
        let entity = try XCTUnwrap(model.entitiesByName["CDSpeakingAttempt"])
        XCTAssertTrue(model.entities(forConfigurationName: "Learner")?.contains(entity) ?? false)
        XCTAssertFalse(model.entities(forConfigurationName: "Content")?.contains(entity) ?? true)
        XCTAssertTrue(entity.uniquenessConstraints.isEmpty)
        XCTAssertTrue(entity.relationshipsByName.isEmpty)
        for attribute in entity.attributesByName.values {
            XCTAssertTrue(attribute.isOptional || attribute.defaultValue != nil, attribute.name)
            XCTAssertNotEqual(attribute.attributeType, .binaryDataAttributeType, attribute.name)
        }
        XCTAssertEqual(
            Set(entity.attributesByName.keys),
            ["id", "taskID", "transcript", "transcriptEdited", "speakingSeconds", "createdAt", "feedbackJSON"]
        )
    }

    func testOlderModelVersionsAreStillInTheBundle() {
        XCTAssertNil(PersistenceController.loadModel(version: "HanguStep v2")?.entitiesByName["CDSpeakingAttempt"])
        XCTAssertNotNil(PersistenceController.loadModel(version: "HanguStep v3")?.entitiesByName["CDSpeakingAttempt"])
        XCTAssertNotNil(PersistenceController.loadModel(version: "HanguStep v1"))
    }
}
