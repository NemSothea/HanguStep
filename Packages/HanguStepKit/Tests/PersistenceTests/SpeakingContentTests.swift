import Domain
@testable import Persistence
import XCTest

final class SpeakingContentTests: XCTestCase {
    func testBundledSpeakingTasksAreValid() throws {
        let tasks = try BundledSpeakingTasks().load()
        XCTAssertEqual(tasks.count, 60)
        XCTAssertEqual(tasks.filter { $0.level == .level3 }.count, 15)
        XCTAssertEqual(tasks.filter { $0.level == .level4 }.count, 15)
        XCTAssertEqual(tasks.filter { $0.level == .level5 }.count, 15)
        XCTAssertEqual(tasks.filter { $0.level == .level6 }.count, 15)
        XCTAssertEqual(Set(tasks.map(\.type)), Set(SpeakingTaskType.allCases))
        for task in tasks {
            XCTAssertTrue(task.id.rawValue.hasPrefix("s.\(task.level.rawValue)."), task.id.rawValue)
            XCTAssertEqual(task.material != nil, task.type == .completeConversation, task.id.rawValue)
            XCTAssertFalse(task.tips.khmer.isEmpty, task.id.rawValue)
        }
    }

    func testEveryGrammarLinkExistsInTheLibrary() throws {
        let patterns = Set(try BundledContent.load().package.grammar.map(\.id))
        for task in try BundledSpeakingTasks().load() {
            if let id = task.grammar.id { XCTAssertTrue(patterns.contains(id), "\(task.id): \(id)") }
        }
    }

    func testAModelAnswerPassesItsOwnOfflineChecks() async throws {
        for task in try BundledSpeakingTasks().load() {
            let feedback = try await MockAssistantProvider().reviewSpeaking(SpeakingReviewRequest(
                task: task, transcript: task.modelAnswer, speakingSeconds: Double(task.answerSeconds), transcriptEdited: false, language: .english
            ))
            XCTAssertFalse(feedback.checks.contains { $0.passed == false }, "\(task.id): \(feedback.checks)")
        }
    }

    func testBrokenTasksAreRejected() throws {
        XCTAssertNoThrow(try load(Self.valid))
        let broken: [(String, (inout [String: Any]) -> Void)] = [
            ("empty translation.km", { $0["translation"] = ["en": "q", "km": " "] }),
            ("prepSeconds", { $0["prepSeconds"] = 0 }),
            ("prepSeconds", { $0["answerSeconds"] = -1 }),
            ("1 hints", { $0["hints"] = [Self.hint("주말")] }),
            ("4 hints", { $0["hints"] = [Self.hint("주말"), Self.hint("쉬"), Self.hint("집"), Self.hint("저")] }),
            ("hint 영화 does not occur", { $0["hints"] = [Self.hint("주말"), Self.hint("영화")] }),
            ("hint with empty km", { $0["hints"] = [Self.hint("주말"), ["ko": "쉬다", "match": ["쉬"], "en": "rest", "km": ""]] }),
            ("grammar -더라도 does not occur", { $0["grammar"] = ["pattern": "-더라도", "match": ["더라도"]] }),
            ("completeConversation needs material", { $0["type"] = "completeConversation" }),
            ("level 9", { $0["level"] = 9 }),
            ("empty modelAnswer", { $0["modelAnswer"] = "" }),
        ]
        for (expected, change) in broken {
            var item = Self.valid
            change(&item)
            XCTAssertThrowsError(try load(item), expected) { error in
                XCTAssertTrue("\(error)".contains(expected), "\(error) should mention \(expected)")
            }
        }
    }

    func testDuplicateIdsAndMalformedFilesAreRejected() throws {
        XCTAssertThrowsError(try load(Self.valid, Self.valid)) { XCTAssertTrue("\($0)".contains("duplicate id")) }
        var missingField = Self.valid
        missingField["grammar"] = nil
        XCTAssertThrowsError(try load(missingField)) { error in
            guard case BundledSpeakingTasks.Error.malformed = error else { return XCTFail("\(error)") }
        }
    }

    func testAMissingFolderMeansNoTasks() throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        XCTAssertEqual(try BundledSpeakingTasks(contentDirectory: empty).load(), [])
    }

    // MARK: Helpers

    private static func hint(_ word: String) -> [String: Any] {
        ["ko": word, "match": [word], "en": "x", "km": "ក"]
    }

    private static var valid: [String: Any] { [
        "id": "s.3.900", "type": "answerQuestion", "level": 3, "prompt": "주말에 무엇을 합니까?",
        "translation": ["en": "What do you do at the weekend?", "km": "តើអ្នកធ្វើអ្វីនៅចុងសប្តាហ៍?"],
        "prepSeconds": 20, "answerSeconds": 30,
        "hints": [hint("주말"), ["ko": "쉬다", "match": ["쉬"], "en": "to rest", "km": "សម្រាក"]],
        "grammar": ["id": "grammar.0303", "pattern": "-기 때문에", "match": ["기때문에"]],
        "modelAnswer": "저는 피곤하기 때문에 주말에 집에서 쉽니다.",
        "tips": ["en": "t", "km": "ត"], "review": "pending",
    ] }

    private func load(_ items: [String: Any]...) throws -> [SpeakingTask] {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("speaking", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try JSONSerialization.data(withJSONObject: ["tasks": items]).write(to: folder.appendingPathComponent("tasks.json"))
        return try BundledSpeakingTasks(contentDirectory: root).load()
    }
}
