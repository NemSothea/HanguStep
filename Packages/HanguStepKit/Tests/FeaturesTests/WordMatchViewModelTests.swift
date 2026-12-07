import DesignSystem
import Domain
@testable import Features
import Persistence
import XCTest

/// Drives Word Match with fixed boards and a hand-moved clock (ADR-016 criteria 6-8).
@MainActor
final class WordMatchViewModelTests: XCTestCase {
    private final class ManualClock: DateProvider, @unchecked Sendable {
        private let lock = NSLock()
        private var current = Date(timeIntervalSince1970: 1_700_000_000)
        func now() -> Date { lock.lock(); defer { lock.unlock() }; return current }
        func advance(_ seconds: TimeInterval) { lock.lock(); current += seconds; lock.unlock() }
    }

    private struct FixedBoards: StartWordMatchUseCase {
        let boards: [WordMatchBoard]
        func execute(levels: Set<TOPIKLevel>) async throws -> [WordMatchBoard] {
            guard !boards.isEmpty else { throw DomainError.emptyPool }
            return boards
        }
    }

    private let clock = ManualClock()

    private func pair(_ n: Int) -> WordMatchPair {
        WordMatchPair(id: VocabularyID("vocab.\(n)"), hangul: "단어\(n)", meaning: Gloss(english: "word \(n)", khmer: "ពាក្យ \(n)"))
    }

    private func board(_ range: ClosedRange<Int>) -> WordMatchBoard {
        let pairs = range.map(pair)
        return WordMatchBoard(pairs: pairs, meaningOrder: pairs.reversed().map(\.id))
    }

    private func makeGame(boards: [WordMatchBoard], timed: Bool = true, meaning: WordMatchMeaning = .both) -> WordMatchViewModel {
        let settings = InMemoryLearnerSettingsRepository()
        let empty = InMemoryQuestionRepository(questions: [])
        let attempts = InMemoryAttemptRepository()
        let sessions = InMemoryStudySessionRepository()
        let schedules = InMemoryReviewScheduleRepository()
        let vocabulary = InMemoryVocabularyRepository(items: [])
        let grammar = InMemoryGrammarRepository(patterns: [])
        let bookmarks = InMemoryBookmarkRepository()
        let notes = InMemoryLearnerNoteRepository()
        let dependencies = AppDependencies(
            loadDashboardSummary: LoadDashboardSummary(vocabulary: vocabulary, grammar: grammar, attempts: attempts, sessions: sessions, schedules: schedules, settings: settings),
            loadProgressReport: LoadProgressReport(attempts: attempts, sessions: sessions, schedules: schedules, settings: settings, vocabulary: vocabulary, grammar: grammar),
            listReviewQueue: ListReviewQueue(schedules: schedules, settings: settings, vocabulary: vocabulary, grammar: grammar),
            browseVocabulary: BrowseVocabulary(vocabulary: vocabulary),
            getVocabularyDetail: GetVocabularyDetail(vocabulary: vocabulary, bookmarks: bookmarks, notes: notes),
            browseGrammar: BrowseGrammar(grammar: grammar),
            getGrammarDetail: GetGrammarDetail(grammar: grammar, questions: empty, bookmarks: bookmarks, notes: notes),
            toggleBookmark: ToggleBookmark(bookmarks: bookmarks),
            listBookmarks: ListBookmarks(bookmarks: bookmarks, vocabulary: vocabulary, grammar: grammar),
            saveNote: SaveNote(notes: notes),
            startQuiz: StartQuizSession(questions: empty, sessions: sessions, attempts: attempts, schedules: schedules, settings: settings, deviceName: "test"),
            resumeQuiz: ResumeQuizSession(questions: empty, sessions: sessions, attempts: attempts),
            submitAnswer: SubmitAnswer(sessions: sessions, attempts: attempts, schedules: schedules),
            finishQuiz: FinishQuizSession(sessions: sessions, attempts: attempts, questions: empty),
            listMistakes: ListMistakes(attempts: attempts, vocabulary: vocabulary, grammar: grammar),
            listHistory: ListQuizHistory(sessions: sessions, attempts: attempts),
            loadSettings: LoadSettings(repository: settings),
            saveSettings: SaveSettings(repository: settings),
            pronouncer: SilentPronouncer(),
            startWordMatch: FixedBoards(boards: boards)
        )
        return WordMatchViewModel(setup: WordMatchSetup(meaning: meaning, timed: timed), dependencies: dependencies, dates: clock, missDuration: .milliseconds(1))
    }

    private func match(_ game: WordMatchViewModel, _ n: Int, meaningFirst: Bool = false) {
        let id = VocabularyID("vocab.\(n)")
        if meaningFirst {
            game.tapMeaning(id); game.tapWord(id)
        } else {
            game.tapWord(id); game.tapMeaning(id)
        }
    }

    func testMatchingInEitherTapOrderAndClearingBoards() async {
        let game = makeGame(boards: [board(1...5), board(6...10)])
        await game.load()
        XCTAssertEqual(game.phase, .playing)
        XCTAssertEqual(game.board?.meanings.first?.id, VocabularyID("vocab.5"), "right column in the board's order")

        game.tapWord(VocabularyID("vocab.1"))
        XCTAssertEqual(game.wordState(VocabularyID("vocab.1")), .selected)
        game.tapWord(VocabularyID("vocab.1"))
        XCTAssertEqual(game.wordState(VocabularyID("vocab.1")), .idle, "tapping again deselects")

        match(game, 1)
        match(game, 2, meaningFirst: true)
        XCTAssertEqual(game.wordState(VocabularyID("vocab.1")), .matched)
        XCTAssertEqual(game.meaningState(VocabularyID("vocab.2")), .matched)
        for n in 3...5 { match(game, n) }
        XCTAssertEqual(game.game.boardsCleared, 1)
        XCTAssertEqual(game.board?.pairs.first?.id, VocabularyID("vocab.6"), "next board appears")
        XCTAssertEqual(game.wordState(VocabularyID("vocab.6")), .idle)
    }

    func testWrongPairIsMarkedThenClears() async throws {
        let game = makeGame(boards: [board(1...5)])
        await game.load()
        game.tapWord(VocabularyID("vocab.1"))
        game.tapMeaning(VocabularyID("vocab.2"))
        XCTAssertEqual(game.wordState(VocabularyID("vocab.1")), .wrong)
        XCTAssertEqual(game.meaningState(VocabularyID("vocab.2")), .wrong)
        XCTAssertEqual(game.game.misses, 1)
        for _ in 0..<200 where game.lastMiss != nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(game.wordState(VocabularyID("vocab.1")), .idle, "the mark clears after a moment")
    }

    func testFinishesWhenAllBoardsAreCleared() async {
        let game = makeGame(boards: [board(1...5)])
        await game.load()
        game.tapWord(VocabularyID("vocab.1")); game.tapMeaning(VocabularyID("vocab.3"))
        for n in 1...5 { match(game, n) }
        guard case let .finished(result) = game.phase else { return XCTFail("expected finished, got \(game.phase)") }
        XCTAssertEqual(result.pairsMatched, 5)
        XCTAssertEqual(result.firstTryMatches, 4)
        XCTAssertEqual(result.misses, 1)
        XCTAssertEqual(result.boardsCleared, 1)
    }

    func testTimedGameEndsAtNinetySeconds() async {
        let game = makeGame(boards: [board(1...5), board(6...10)])
        await game.load()
        XCTAssertEqual(game.clockSeconds, 90)
        match(game, 1)
        clock.advance(45)
        game.tick()
        XCTAssertEqual(game.clockSeconds, 45)
        XCTAssertTrue(game.isPlaying)
        clock.advance(45)
        game.tick()
        guard case let .finished(result) = game.phase else { return XCTFail("expected finished, got \(game.phase)") }
        XCTAssertEqual(result.pairsMatched, 1)
        XCTAssertEqual(result.duration, 90)
        XCTAssertTrue(result.timed)
    }

    func testUntimedGameCountsUpAndNeverTimesOut() async {
        let game = makeGame(boards: [board(1...5)], timed: false)
        await game.load()
        XCTAssertEqual(game.clockSeconds, 0)
        clock.advance(600)
        game.tick()
        XCTAssertEqual(game.clockSeconds, 600)
        XCTAssertTrue(game.isPlaying)
        game.end()
        guard case let .finished(result) = game.phase else { return XCTFail("expected finished") }
        XCTAssertFalse(result.timed)
        XCTAssertEqual(result.duration, 600)
    }

    func testMeaningTextFollowsChosenLanguage() async {
        let item = pair(1)
        XCTAssertEqual(makeGame(boards: [], meaning: .khmer).meaningText(item), "ពាក្យ 1")
        XCTAssertEqual(makeGame(boards: [], meaning: .english).meaningText(item), "word 1")
        XCTAssertEqual(makeGame(boards: [], meaning: .both).meaningText(item), "word 1\nពាក្យ 1")
    }

    func testTooFewWordsShowsAMessage() async {
        let game = makeGame(boards: [])
        await game.load()
        guard case let .failed(message) = game.phase else { return XCTFail("expected failed") }
        XCTAssertTrue(message.contains("Not enough words"))
    }
}
