import DesignSystem
import Domain
@testable import Features
import Persistence
import XCTest

/// Drives Speed Round over real use cases and in-memory repositories, with a
/// clock the test moves by hand (ADR-016 acceptance criteria 2, 3 and 5).
@MainActor
final class SpeedRoundViewModelTests: XCTestCase {
    private final class ManualClock: DateProvider, @unchecked Sendable {
        private let lock = NSLock()
        private var current: Date
        init(_ start: Date) { current = start }
        func now() -> Date { lock.lock(); defer { lock.unlock() }; return current }
        func advance(_ seconds: TimeInterval) { lock.lock(); current += seconds; lock.unlock() }
    }

    private let clock = ManualClock(Date(timeIntervalSince1970: 1_700_000_000))
    private var dependencies: AppDependencies!
    private var attempts: InMemoryAttemptRepository!
    private var sessions: InMemoryStudySessionRepository!
    private var schedules: InMemoryReviewScheduleRepository!

    override func setUp() {
        let questions = InMemoryQuestionRepository(questions: SampleContent.questions)
        attempts = InMemoryAttemptRepository()
        sessions = InMemoryStudySessionRepository()
        schedules = InMemoryReviewScheduleRepository()
        let vocabulary = InMemoryVocabularyRepository(items: SampleContent.vocabulary)
        let grammar = InMemoryGrammarRepository(patterns: SampleContent.grammar)
        let bookmarks = InMemoryBookmarkRepository()
        let notes = InMemoryLearnerNoteRepository()
        let settings = InMemoryLearnerSettingsRepository()
        dependencies = AppDependencies(
            loadDashboardSummary: LoadDashboardSummary(vocabulary: vocabulary, grammar: grammar, attempts: attempts, sessions: sessions, schedules: schedules, settings: settings),
            loadProgressReport: LoadProgressReport(attempts: attempts, sessions: sessions, schedules: schedules, settings: settings, vocabulary: vocabulary, grammar: grammar),
            listReviewQueue: ListReviewQueue(schedules: schedules, settings: settings, vocabulary: vocabulary, grammar: grammar),
            browseVocabulary: BrowseVocabulary(vocabulary: vocabulary),
            getVocabularyDetail: GetVocabularyDetail(vocabulary: vocabulary, bookmarks: bookmarks, notes: notes),
            browseGrammar: BrowseGrammar(grammar: grammar),
            getGrammarDetail: GetGrammarDetail(grammar: grammar, questions: questions, bookmarks: bookmarks, notes: notes),
            toggleBookmark: ToggleBookmark(bookmarks: bookmarks),
            listBookmarks: ListBookmarks(bookmarks: bookmarks, vocabulary: vocabulary, grammar: grammar),
            saveNote: SaveNote(notes: notes),
            startQuiz: StartQuizSession(questions: questions, sessions: sessions, attempts: attempts, schedules: schedules, settings: settings, shuffler: IdentityShuffler(), dates: clock, deviceName: "test"),
            resumeQuiz: ResumeQuizSession(questions: questions, sessions: sessions, attempts: attempts, dates: clock),
            submitAnswer: SubmitAnswer(sessions: sessions, attempts: attempts, schedules: schedules, dates: clock),
            finishQuiz: FinishQuizSession(sessions: sessions, attempts: attempts, questions: questions, dates: clock),
            listMistakes: ListMistakes(attempts: attempts, vocabulary: vocabulary, grammar: grammar),
            listHistory: ListQuizHistory(sessions: sessions, attempts: attempts),
            loadSettings: LoadSettings(repository: settings),
            saveSettings: SaveSettings(repository: settings),
            pronouncer: SilentPronouncer(),
            speedRoundBest: LoadSpeedRoundBest(sessions: sessions, attempts: attempts)
        )
    }

    private func makeRound(timed: Bool = true) -> SpeedRoundViewModel {
        SpeedRoundViewModel(setup: SpeedRoundSetup(pool: .mixed, timed: timed), dependencies: dependencies, dates: clock, flashDuration: .zero)
    }

    private func answerCorrectly(_ viewModel: SpeedRoundViewModel) async throws {
        let question = try XCTUnwrap(viewModel.currentQuestion)
        await viewModel.answer(question.correctOptionID)
    }

    func testTimedRoundEndsAtSixtySecondsAndDropsQuestionOnScreen() async throws {
        let viewModel = makeRound()
        await viewModel.load()
        XCTAssertEqual(viewModel.phase, .playing(index: 0))
        XCTAssertEqual(viewModel.remaining, 60)

        try await answerCorrectly(viewModel)
        clock.advance(30)
        await viewModel.tick()
        XCTAssertEqual(viewModel.phase, .playing(index: 1), "still running at 30 s")
        XCTAssertEqual(viewModel.remaining, 30)

        clock.advance(30)
        await viewModel.tick()
        guard case let .finished(result) = viewModel.phase else { return XCTFail("expected finished, got \(viewModel.phase)") }
        XCTAssertEqual(result.score.points, 10)
        XCTAssertEqual(result.quiz.answered, 1)
        let recorded = try await attempts.allAttempts()
        XCTAssertEqual(recorded.count, 1, "question 2 was on screen at zero and is not recorded")
        let session = try await sessions.session(id: result.quiz.session.id)
        XCTAssertEqual(session?.mode, .speedRound)
        XCTAssertEqual(session?.isFinished, true)
    }

    func testEachAnswerRecordsOneAttemptAndMovesSchedule() async throws {
        let viewModel = makeRound()
        await viewModel.load()
        let first = try XCTUnwrap(viewModel.currentQuestion)
        try await answerCorrectly(viewModel)
        let second = try XCTUnwrap(viewModel.currentQuestion)
        await viewModel.answer(try XCTUnwrap(second.options.first { $0.id != second.correctOptionID }).id)

        let recorded = try await attempts.allAttempts()
        XCTAssertEqual(recorded.map(\.questionID), [first.id, second.id])
        XCTAssertEqual(recorded.map(\.isCorrect), [true, false])
        for question in [first, second] {
            let target = try XCTUnwrap(question.learningTarget)
            let schedule = try await schedules.schedule(for: target)
            XCTAssertNotNil(schedule, "SM-2 moved for \(question.id)")
        }
        XCTAssertEqual(viewModel.score.points, 10)
        XCTAssertEqual(viewModel.score.streak, 0)
    }

    func testAnswerInFlightAtZeroIsKeptThenRoundEnds() async throws {
        let viewModel = makeRound()
        await viewModel.load()
        // The tick has not fired yet when the answer lands after zero.
        clock.advance(60.2)
        try await answerCorrectly(viewModel)
        guard case let .finished(result) = viewModel.phase else { return XCTFail("expected finished, got \(viewModel.phase)") }
        XCTAssertEqual(result.quiz.answered, 1)
    }

    func testRoundEndsWhenQuestionsRunOut() async throws {
        let viewModel = makeRound()
        await viewModel.load()
        for _ in SampleContent.questions.indices {
            try await answerCorrectly(viewModel)
        }
        guard case let .finished(result) = viewModel.phase else { return XCTFail("expected finished, got \(viewModel.phase)") }
        XCTAssertEqual(result.score.correct, SampleContent.questions.count)
    }

    func testUntimedRoundHasNoClockAndIsAPlainQuiz() async throws {
        let viewModel = makeRound(timed: false)
        await viewModel.load()
        XCTAssertNil(viewModel.remaining)
        XCTAssertEqual(viewModel.progressText, "1 of \(SampleContent.questions.count)")
        clock.advance(600)
        await viewModel.tick()
        XCTAssertEqual(viewModel.phase, .playing(index: 0), "no clock, no timeout")
        await viewModel.end()
        guard case let .finished(result) = viewModel.phase else { return XCTFail("expected finished") }
        XCTAssertEqual(result.quiz.session.mode, .quiz)
        XCTAssertFalse(result.isNewBest, "untimed rounds never set a best")
    }

    func testPersonalBestComparesWithEarlierTimedRounds() async throws {
        let first = makeRound()
        await first.load()
        try await answerCorrectly(first)
        try await answerCorrectly(first)
        await first.end()
        guard case let .finished(firstResult) = first.phase else { return XCTFail("expected finished") }
        XCTAssertNil(firstResult.previousBest)
        XCTAssertTrue(firstResult.isNewBest)

        let second = makeRound()
        await second.load()
        XCTAssertEqual(second.previousBest, 20)
        try await answerCorrectly(second)
        await second.end()
        guard case let .finished(secondResult) = second.phase else { return XCTFail("expected finished") }
        XCTAssertFalse(secondResult.isNewBest)
        let best = try await dependencies.speedRoundBest.execute()
        XCTAssertEqual(best, 20)
    }

    func testFlashShowsCorrectAndSelectedOptions() async throws {
        let viewModel = SpeedRoundViewModel(setup: SpeedRoundSetup(), dependencies: dependencies, dates: clock, flashDuration: .seconds(5))
        await viewModel.load()
        let question = try XCTUnwrap(viewModel.currentQuestion)
        let wrong = try XCTUnwrap(question.options.first { $0.id != question.correctOptionID })
        let answering = Task { await viewModel.answer(wrong.id) }
        // Wait until the answer is saved and the flash is up.
        for _ in 0..<200 where viewModel.flash == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(viewModel.optionState(for: wrong), .incorrect)
        XCTAssertEqual(viewModel.optionState(for: question.options.first { $0.id == question.correctOptionID }!), .correct)
        answering.cancel()
        await answering.value
    }
}
