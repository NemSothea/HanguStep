import Domain
@testable import Persistence
import XCTest

/// Speed Round rules (ADR-016): scoring, clock, personal best, resume.
final class SpeedRoundTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: Score

    func testMultiplierSteps() {
        XCTAssertEqual((1...12).map(SpeedRoundRules.multiplier(forStreak:)), [1, 1, 1, 1, 2, 2, 2, 2, 2, 3, 3, 3])
    }

    func testScoreForScriptedSequence() {
        var score = SpeedRoundScore()
        // 5 correct: 10+10+10+10+20
        for _ in 0..<5 { score.record(isCorrect: true) }
        XCTAssertEqual(score.points, 60)
        XCTAssertEqual(score.nextMultiplier, 2)
        // A miss resets the run and earns nothing.
        XCTAssertEqual(score.record(isCorrect: false), 0)
        XCTAssertEqual(score.streak, 0)
        XCTAssertEqual(score.nextMultiplier, 1)
        // 10 correct: 4×10 + 5×20 + 1×30
        for _ in 0..<10 { score.record(isCorrect: true) }
        XCTAssertEqual(score.points, 60 + 40 + 100 + 30)
        XCTAssertEqual(score.answered, 16)
        XCTAssertEqual(score.correct, 15)
        XCTAssertEqual(score.bestStreak, 10)
        XCTAssertEqual(score.nextMultiplier, 3)
    }

    func testReplayUsesAnswerOrderNotArrayOrder() {
        let answers = [true, true, true, true, true, false]
        let attempts = answers.enumerated().map { index, isCorrect in
            attempt(session: StudySessionID("s"), question: QuestionID("q\(index)"), isCorrect: isCorrect, at: t0.addingTimeInterval(Double(index)))
        }
        let expected = SpeedRoundScore.replay(attempts)
        XCTAssertEqual(expected.points, 60)
        XCTAssertEqual(SpeedRoundScore.replay(attempts.reversed()), expected)
    }

    // MARK: Clock

    func testClockCountsDownAndStopsAtZero() {
        let clock = SpeedRoundClock(startedAt: t0)
        XCTAssertEqual(clock.remaining(at: t0), 60)
        XCTAssertEqual(clock.remaining(at: t0.addingTimeInterval(59.5)), 0.5, accuracy: 0.001)
        XCTAssertFalse(clock.isOver(at: t0.addingTimeInterval(59.9)))
        XCTAssertTrue(clock.isOver(at: t0.addingTimeInterval(60)))
        XCTAssertEqual(clock.remaining(at: t0.addingTimeInterval(90)), 0)
    }

    // MARK: Personal best

    func testBestIsHighestFinishedTimedRound() async throws {
        let sessions = InMemoryStudySessionRepository()
        let attempts = InMemoryAttemptRepository()
        // Timed, 5 correct = 60 points.
        try await addRound(id: StudySessionID("a"), mode: .speedRound, answers: Array(repeating: true, count: 5), finished: true, sessions: sessions, attempts: attempts)
        // Timed, 2 correct = 20 points.
        try await addRound(id: StudySessionID("b"), mode: .speedRound, answers: [true, false, true], finished: true, sessions: sessions, attempts: attempts)
        // Ordinary quiz (also how an untimed round is stored) with a higher score: ignored.
        try await addRound(id: StudySessionID("c"), mode: .quiz, answers: Array(repeating: true, count: 10), finished: true, sessions: sessions, attempts: attempts)
        // Unfinished timed round: ignored.
        try await addRound(id: StudySessionID("d"), mode: .speedRound, answers: Array(repeating: true, count: 10), finished: false, sessions: sessions, attempts: attempts)

        let best = try await LoadSpeedRoundBest(sessions: sessions, attempts: attempts).execute()
        XCTAssertEqual(best, 60)
    }

    func testNoBestWithoutTimedRounds() async throws {
        let best = try await LoadSpeedRoundBest(sessions: InMemoryStudySessionRepository(), attempts: InMemoryAttemptRepository()).execute()
        XCTAssertNil(best)
    }

    // MARK: Session creation and resume

    func testTimedConfigurationCreatesSpeedRoundSession() async throws {
        let sessions = InMemoryStudySessionRepository()
        let snapshot = try await StartQuizSession(
            questions: InMemoryQuestionRepository(questions: SampleContent.questions), sessions: sessions,
            attempts: InMemoryAttemptRepository(), schedules: InMemoryReviewScheduleRepository(),
            settings: InMemoryLearnerSettingsRepository(), shuffler: IdentityShuffler(), dates: FixedDateProvider(t0), deviceName: "test"
        ).execute(QuizConfiguration(pool: .mixed, count: SpeedRoundRules.timedQuestionCount, mode: .speedRound))
        let stored = try await sessions.session(id: snapshot.session.id)
        XCTAssertEqual(stored?.mode, .speedRound)
    }

    func testUnfinishedSpeedRoundIsClosedNotResumed() async throws {
        let sessions = InMemoryStudySessionRepository()
        let attempts = InMemoryAttemptRepository()
        let questions = InMemoryQuestionRepository(questions: SampleContent.questions)
        let ids = SampleContent.questions.prefix(3).map(\.id)
        // An older unfinished quiz, then a newer Speed Round interrupted by a crash.
        try await sessions.save(StudySession(id: StudySessionID("quiz"), mode: .quiz, startedAt: t0, questionIDs: ids, deviceName: "test"))
        try await sessions.save(StudySession(id: StudySessionID("round"), mode: .speedRound, startedAt: t0.addingTimeInterval(10), questionIDs: ids, deviceName: "test"))

        let resumed = try await ResumeQuizSession(questions: questions, sessions: sessions, attempts: attempts, dates: FixedDateProvider(t0.addingTimeInterval(100))).execute()
        XCTAssertEqual(resumed?.session.id, StudySessionID("quiz"), "the quiz behind the round is offered")
        let round = try await sessions.session(id: StudySessionID("round"))
        XCTAssertEqual(round?.endedAt, t0.addingTimeInterval(100), "the round is closed with the answers it has")
    }

    // MARK: Helpers

    private func attempt(session: StudySessionID, question: QuestionID, isCorrect: Bool, at date: Date) -> Attempt {
        Attempt(id: AttemptID("\(session.rawValue)-\(question.rawValue)"), sessionID: session, questionID: question,
                selectedOptionID: OptionID(isCorrect ? "right" : "wrong"), isCorrect: isCorrect, answeredAt: date, responseTime: 1)
    }

    private func addRound(id: StudySessionID, mode: StudyMode, answers: [Bool], finished: Bool,
                          sessions: InMemoryStudySessionRepository, attempts: InMemoryAttemptRepository) async throws {
        let questionIDs = answers.indices.map { QuestionID("\(id.rawValue)-q\($0)") }
        try await sessions.save(StudySession(id: id, mode: mode, startedAt: t0, endedAt: finished ? t0.addingTimeInterval(60) : nil,
                                             questionIDs: questionIDs, deviceName: "test"))
        for (index, isCorrect) in answers.enumerated() {
            try await attempts.record(attempt(session: id, question: questionIDs[index], isCorrect: isCorrect, at: t0.addingTimeInterval(Double(index))))
        }
    }
}
