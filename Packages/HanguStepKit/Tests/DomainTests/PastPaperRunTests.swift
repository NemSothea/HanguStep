import Domain
import Foundation
import XCTest

/// One pass through a private past paper (ADR-017).
final class PastPaperRunTests: XCTestCase {
    static func question(_ number: Int, answer: Int) -> PastPaperQuestion {
        PastPaperQuestion(number: number, instruction: "문제 \(number)", options: ["가", "나", "다", "라"], answer: answer)
    }

    static let paper = PastPaper(id: "test", title: "제1회 TOPIK II 듣기", items: [
        PastPaperItem(id: "4", audio: URL(fileURLWithPath: "/tmp/4.m4a"), script: "여자: 안녕하세요.", questions: [question(4, answer: 1)]),
        PastPaperItem(id: "21-22", audio: URL(fileURLWithPath: "/tmp/21.m4a"), script: "남자: 네.", questions: [question(21, answer: 2), question(22, answer: 3)]),
    ])

    func testStepsFollowPaperOrderAndMarkNewRecordings() {
        var run = PastPaperRun(paper: Self.paper)
        XCTAssertEqual(Self.paper.questionCount, 3)
        XCTAssertEqual(run.question?.number, 4)
        XCTAssertTrue(run.startsItem)
        run.choose(1); run.advance()
        XCTAssertEqual(run.question?.number, 21)
        XCTAssertTrue(run.startsItem)
        run.choose(2); run.advance()
        XCTAssertEqual(run.question?.number, 22)
        XCTAssertFalse(run.startsItem, "22 shares the 21-22 recording")
        XCTAssertEqual(run.item?.id, "21-22")
        run.choose(0); run.advance()
        XCTAssertTrue(run.isFinished)
        XCTAssertNil(run.question)
    }

    func testOnlyTheFirstChoiceCounts() {
        var run = PastPaperRun(paper: Self.paper)
        XCTAssertFalse(run.choose(0))
        XCTAssertFalse(run.choose(1), "a second tap cannot fix a wrong answer")
        XCTAssertEqual(run.currentChoice, 0)
    }

    func testScoreAndMissedQuestions() {
        var run = PastPaperRun(paper: Self.paper)
        XCTAssertTrue(run.choose(1)); run.advance()
        XCTAssertFalse(run.choose(0)); run.advance()
        XCTAssertTrue(run.choose(3)); run.advance()
        XCTAssertEqual(run.answeredCount, 3)
        XCTAssertEqual(run.correctCount, 2)
        XCTAssertEqual(run.missed.map(\.number), [21])
    }

    func testOutOfRangeChoiceIsIgnored() {
        var run = PastPaperRun(paper: Self.paper)
        XCTAssertFalse(run.choose(7))
        XCTAssertNil(run.currentChoice)
    }
}
