import Domain
@testable import Persistence
import XCTest

/// Word Match rules (ADR-016): deck order, board building, game state, no writes.
final class WordMatchTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func word(_ n: Int, en: String? = nil, km: String? = nil, hangul: String? = nil, level: TOPIKLevel = .level1) -> VocabularyItem {
        VocabularyItem(
            id: VocabularyID("vocab.\(n)"), hangul: hangul ?? "단어\(n)", romanization: "", partOfSpeech: .noun, level: level,
            category: "test", meaning: Gloss(english: en ?? "word \(n)", khmer: km ?? "ពាក្យ \(n)"),
            source: ContentSource(origin: .curated, name: "test", license: "test"), contentVersion: 1
        )
    }

    private func ids(_ items: [VocabularyItem]) -> [String] { items.map(\.id.rawValue) }

    // MARK: Deck order

    func testOrderPutsDueThenMissedThenRestWithoutRepeats() {
        let words = (1...8).map { word($0) }
        let ordered = WordMatchDeck.order(
            vocabulary: words,
            due: [.vocabulary(VocabularyID("vocab.5")), .grammar(GrammarID("grammar.1")), .vocabulary(VocabularyID("vocab.99"))],
            missed: [.vocabulary(VocabularyID("vocab.3")), .vocabulary(VocabularyID("vocab.5"))],
            shuffler: IdentityShuffler()
        )
        XCTAssertEqual(ids(ordered), ["vocab.5", "vocab.3", "vocab.1", "vocab.2", "vocab.4", "vocab.6", "vocab.7", "vocab.8"],
                       "grammar targets and retired words are skipped; vocab.5 appears once")
    }

    // MARK: Boards

    func testBoardsHaveFiveWordsWithDistinctMeaningsAndHangul() {
        let words = [
            word(1, en: "contract"), word(2, en: "Contract "), // same English meaning after trimming and case
            word(3), word(4, km: "ពាក្យ 3"),                     // same Khmer meaning as 3
            word(5, hangul: "단어1"),                            // same hangul as 1
            word(6), word(7), word(8), word(9), word(10), word(11), word(12),
        ]
        let boards = WordMatchDeck.boards(from: words, shuffler: IdentityShuffler())
        XCTAssertEqual(boards.count, 2, "12 words make 2 full boards; the last 2 are dropped")
        XCTAssertEqual(boards[0].pairs.map(\.id.rawValue), ["vocab.1", "vocab.3", "vocab.6", "vocab.7", "vocab.8"])
        XCTAssertEqual(boards[1].pairs.map(\.id.rawValue), ["vocab.2", "vocab.4", "vocab.5", "vocab.9", "vocab.10"])
        for board in boards {
            XCTAssertEqual(Set(board.pairs.map(\.hangul)).count, 5)
            XCTAssertEqual(Set(board.pairs.map { $0.meaning.english.trimmingCharacters(in: .whitespaces).lowercased() }).count, 5)
            XCTAssertEqual(Set(board.pairs.map(\.meaning.khmer)).count, 5)
            XCTAssertEqual(Set(board.meaningOrder), Set(board.pairs.map(\.id)), "right column holds the same words")
        }
    }

    func testBoardsStopAtMaximum() {
        let boards = WordMatchDeck.boards(from: (1...100).map { word($0) }, maxBoards: 3, shuffler: IdentityShuffler())
        XCTAssertEqual(boards.count, 3)
    }

    func testRightColumnIsShuffled() {
        struct Reverse: Shuffler { func shuffle<T>(_ elements: [T]) -> [T] { elements.reversed() } }
        let board = try! XCTUnwrap(WordMatchDeck.boards(from: (1...5).map { word($0) }, shuffler: Reverse()).first)
        XCTAssertEqual(board.meanings.map(\.id.rawValue), ["vocab.5", "vocab.4", "vocab.3", "vocab.2", "vocab.1"])
    }

    // MARK: Game

    func testGameCountsMatchesFirstTriesMissesAndBoards() {
        let boards = WordMatchDeck.boards(from: (1...10).map { word($0) }, shuffler: IdentityShuffler())
        var game = WordMatchGame(boards: boards)
        let a = VocabularyID("vocab.1"), b = VocabularyID("vocab.2")

        XCTAssertEqual(game.pair(word: a, meaning: b), .missed(word: a, meaning: b))
        XCTAssertEqual(game.pair(word: a, meaning: a), .matched(a))
        XCTAssertNil(game.pair(word: a, meaning: a), "a matched word cannot be paired again")
        XCTAssertNil(game.pair(word: VocabularyID("vocab.6"), meaning: VocabularyID("vocab.6")), "not on this board")
        for n in 2...4 { XCTAssertEqual(game.pair(word: VocabularyID("vocab.\(n)"), meaning: VocabularyID("vocab.\(n)")), .matched(VocabularyID("vocab.\(n)"))) }
        XCTAssertEqual(game.pair(word: VocabularyID("vocab.5"), meaning: VocabularyID("vocab.5")), .boardCleared)
        XCTAssertEqual(game.boardsCleared, 1)
        XCTAssertTrue(game.matched.isEmpty)

        for n in 6...9 { _ = game.pair(word: VocabularyID("vocab.\(n)"), meaning: VocabularyID("vocab.\(n)")) }
        XCTAssertEqual(game.pair(word: VocabularyID("vocab.10"), meaning: VocabularyID("vocab.10")), .finished)
        XCTAssertTrue(game.isFinished)
        XCTAssertEqual(game.pairsMatched, 10)
        XCTAssertEqual(game.misses, 1)
        XCTAssertEqual(game.firstTryMatches, 9, "only vocab.1 needed a second try")
        XCTAssertEqual(game.firstTryAccuracy, 0.9, accuracy: 0.0001)
    }

    // MARK: Use case

    func testStartPutsDueWordsFirstAndWritesNothing() async throws {
        let words = (1...12).map { word($0, level: $0 <= 10 ? .level1 : .level2) }
        let vocabulary = InMemoryVocabularyRepository(items: words)
        let schedules = InMemoryReviewScheduleRepository()
        let attempts = InMemoryAttemptRepository()
        let due = ReviewSchedule(id: ReviewScheduleID("s1"), target: .vocabulary(VocabularyID("vocab.7")), nextReviewDate: now.addingTimeInterval(-60))
        let notDue = ReviewSchedule(id: ReviewScheduleID("s2"), target: .vocabulary(VocabularyID("vocab.8")), nextReviewDate: now.addingTimeInterval(86_400))
        try await schedules.upsert(due)
        try await schedules.upsert(notDue)
        try await attempts.record(Attempt(id: AttemptID("a1"), sessionID: StudySessionID("s"), questionID: QuestionID("q.vm.vocab.9"),
                                          selectedOptionID: OptionID("wrong"), isCorrect: false, answeredAt: now, responseTime: 1,
                                          target: .vocabulary(VocabularyID("vocab.9"))))
        let schedulesBefore = try await schedules.all()
        let attemptsBefore = try await attempts.allAttempts()

        let boards = try await StartWordMatch(vocabulary: vocabulary, schedules: schedules, attempts: attempts,
                                              shuffler: IdentityShuffler(), dates: FixedDateProvider(now)).execute(levels: [.level1])
        XCTAssertEqual(boards.count, 2)
        XCTAssertEqual(boards[0].pairs.prefix(2).map(\.id.rawValue), ["vocab.7", "vocab.9"], "due, then missed")
        XCTAssertTrue(boards.flatMap(\.pairs).allSatisfy { Int($0.id.rawValue.dropFirst(6))! <= 10 }, "level filter applied")

        let schedulesAfter = try await schedules.all()
        let attemptsAfter = try await attempts.allAttempts()
        XCTAssertEqual(Set(schedulesAfter), Set(schedulesBefore), "no schedule written (ADR-016 D2)")
        XCTAssertEqual(attemptsAfter, attemptsBefore, "no attempt written (ADR-016 D2)")
    }

    func testStartThrowsEmptyPoolWithFewerThanOneBoard() async {
        let start = StartWordMatch(vocabulary: InMemoryVocabularyRepository(items: (1...4).map { word($0) }),
                                   schedules: InMemoryReviewScheduleRepository(), attempts: InMemoryAttemptRepository())
        do {
            _ = try await start.execute(levels: [])
            XCTFail("expected emptyPool")
        } catch DomainError.emptyPool {
        } catch {
            XCTFail("unexpected \(error)")
        }
    }
}
