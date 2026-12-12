import DesignSystem
import Domain
@testable import Features
import Foundation
import XCTest

/// Playback and answer flow of a past paper (ADR-017).
@MainActor
final class PastPaperSessionViewModelTests: XCTestCase {
    private static func question(_ number: Int, answer: Int) -> PastPaperQuestion {
        PastPaperQuestion(number: number, instruction: "문제", options: ["가", "나", "다", "라"], answer: answer)
    }

    private static let paper = PastPaper(id: "p", title: "제83회 TOPIK II 듣기", items: [
        PastPaperItem(id: "4", audio: URL(fileURLWithPath: "/tmp/83-04.m4a"), script: "여자: 네.", questions: [question(4, answer: 0)]),
        PastPaperItem(id: "21-22", audio: URL(fileURLWithPath: "/tmp/83-21.m4a"), script: "남자: 네.", questions: [question(21, answer: 1), question(22, answer: 2)]),
    ])

    func testPlaysEachRecordingOnceAndStopsBetweenItems() async throws {
        let spy = SpyPronouncer()
        let viewModel = PastPaperSessionViewModel(paper: Self.paper, pronouncer: spy)
        viewModel.start()
        try await spy.waitForEvents(1)
        viewModel.choose(0)
        viewModel.next()          // to 21: stop, play 21
        try await spy.waitForEvents(3)
        viewModel.choose(1)
        viewModel.next()          // to 22: same recording, nothing
        XCTAssertTrue(viewModel.isSecondOfPair)
        viewModel.choose(0)
        viewModel.next()          // finished: stop
        try await spy.waitForEvents(4)
        let events = await spy.events
        XCTAssertEqual(events, ["audio 83-04.m4a", "stop", "audio 83-21.m4a", "stop"])
        XCTAssertTrue(viewModel.isFinished)
        XCTAssertEqual(viewModel.run.correctCount, 2)
    }

    func testOptionStatesAfterAWrongAnswer() {
        let viewModel = PastPaperSessionViewModel(paper: Self.paper, pronouncer: SpyPronouncer())
        XCTAssertEqual(viewModel.optionState(0), .idle)
        viewModel.choose(2)
        XCTAssertFalse(viewModel.isCorrect)
        XCTAssertEqual(viewModel.optionState(0), .correct)
        XCTAssertEqual(viewModel.optionState(2), .incorrect)
        XCTAssertEqual(viewModel.optionState(1), .dimmed)
        viewModel.choose(0)
        XCTAssertEqual(viewModel.optionState(2), .incorrect, "first choice stays")
    }
}
