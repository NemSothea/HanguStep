import Foundation

/// Word Match rules (ADR-016): match 5 Korean words with their meanings, board after board.
/// Practice only (decision D2 option A): nothing is recorded, so it never touches
/// attempts, sessions or SM-2 schedules.
public enum WordMatchRules {
    public static let boardSize = 5
    public static let duration: TimeInterval = 90
    /// Boards prepared per game. More than anyone clears in 90 s; an untimed game ends after them.
    public static let maxBoards = 40
}

/// Which meaning the right-hand tiles show.
public enum WordMatchMeaning: String, Sendable, CaseIterable {
    case khmer, english, both
}

public struct WordMatchPair: Hashable, Sendable, Identifiable {
    public let id: VocabularyID
    public let hangul: String
    public let meaning: Gloss

    public init(id: VocabularyID, hangul: String, meaning: Gloss) {
        self.id = id
        self.hangul = hangul
        self.meaning = meaning
    }

    init(_ item: VocabularyItem) {
        self.init(id: item.id, hangul: item.hangul, meaning: item.meaning)
    }
}

/// One board: Korean words in deck order on the left, the same words' meanings shuffled on the right.
public struct WordMatchBoard: Hashable, Sendable {
    public let pairs: [WordMatchPair]
    /// Right-column order, as pair ids.
    public let meaningOrder: [VocabularyID]

    public init(pairs: [WordMatchPair], meaningOrder: [VocabularyID]) {
        self.pairs = pairs
        self.meaningOrder = meaningOrder
    }

    public var meanings: [WordMatchPair] {
        let byID = Dictionary(uniqueKeysWithValues: pairs.map { ($0.id, $0) })
        return meaningOrder.compactMap { byID[$0] }
    }
}

/// Builds the boards for one game. Pure, given the shuffler.
public enum WordMatchDeck {
    /// Due words first (most overdue first), then missed words, then the rest shuffled.
    /// Each word appears once.
    public static func order(vocabulary: [VocabularyItem], due: [LearningTarget], missed: [LearningTarget], shuffler: any Shuffler) -> [VocabularyItem] {
        let byID = Dictionary(vocabulary.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var used: Set<VocabularyID> = []
        var ordered: [VocabularyItem] = []
        for target in due + missed {
            guard case let .vocabulary(id) = target, let item = byID[id], used.insert(id).inserted else { continue }
            ordered.append(item)
        }
        ordered += shuffler.shuffle(vocabulary.filter { !used.contains($0.id) })
        return ordered
    }

    /// Splits an ordered deck into boards. A word whose hangul or meaning (English or
    /// Khmer) matches one already on the board waits for a later board, so every
    /// board has exactly one right answer per tile. A last partial board is dropped.
    public static func boards(from ordered: [VocabularyItem], size: Int = WordMatchRules.boardSize, maxBoards: Int = WordMatchRules.maxBoards, shuffler: any Shuffler) -> [WordMatchBoard] {
        var waiting = ordered
        var boards: [WordMatchBoard] = []
        while boards.count < maxBoards, waiting.count >= size {
            var board: [VocabularyItem] = []
            var hanguls: Set<String> = []
            var meanings: Set<String> = []
            var rest: [VocabularyItem] = []
            for item in waiting {
                let keys = meaningKeys(item.meaning)
                if board.count < size, !hanguls.contains(item.hangul), meanings.isDisjoint(with: keys) {
                    board.append(item)
                    hanguls.insert(item.hangul)
                    meanings.formUnion(keys)
                } else {
                    rest.append(item)
                }
            }
            guard board.count == size else { break }
            let pairs = board.map(WordMatchPair.init)
            boards.append(WordMatchBoard(pairs: pairs, meaningOrder: shuffler.shuffle(pairs).map(\.id)))
            waiting = rest
        }
        return boards
    }

    static func meaningKeys(_ gloss: Gloss) -> Set<String> {
        let normalise = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return [
            "en:" + normalise(gloss.english),
            "km:" + normalise(gloss.khmer),
        ]
    }
}

/// State of one game. Pure: the view model feeds it taps and shows the outcome.
public struct WordMatchGame: Hashable, Sendable {
    public enum Outcome: Hashable, Sendable {
        case matched(VocabularyID)
        /// Wrong pair: the Korean word `word` was paired with `meaning`'s meaning.
        case missed(word: VocabularyID, meaning: VocabularyID)
        case boardCleared
        case finished
    }

    public let boards: [WordMatchBoard]
    public private(set) var boardIndex = 0
    public private(set) var matched: Set<VocabularyID> = []
    public private(set) var pairsMatched = 0
    public private(set) var firstTryMatches = 0
    public private(set) var misses = 0
    /// Words on the current board whose Korean tile was in a wrong pair.
    private var missedWords: Set<VocabularyID> = []

    public init(boards: [WordMatchBoard]) {
        self.boards = boards
    }

    public var currentBoard: WordMatchBoard? { boardIndex < boards.count ? boards[boardIndex] : nil }
    public var isFinished: Bool { currentBoard == nil }
    public var boardsCleared: Int { boardIndex }

    /// Share of matched words found without a wrong pair first. 0 when none matched.
    public var firstTryAccuracy: Double { pairsMatched == 0 ? 0 : Double(firstTryMatches) / Double(pairsMatched) }

    /// Tries to pair the Korean word `word` with the meaning tile of `meaning`.
    public mutating func pair(word: VocabularyID, meaning: VocabularyID) -> Outcome? {
        guard let board = currentBoard,
              board.pairs.contains(where: { $0.id == word }), board.pairs.contains(where: { $0.id == meaning }),
              !matched.contains(word), !matched.contains(meaning) else { return nil }
        guard word == meaning else {
            misses += 1
            missedWords.insert(word)
            return .missed(word: word, meaning: meaning)
        }
        matched.insert(word)
        pairsMatched += 1
        if !missedWords.contains(word) { firstTryMatches += 1 }
        guard board.pairs.allSatisfy({ matched.contains($0.id) }) else { return .matched(word) }
        boardIndex += 1
        matched = []
        missedWords = []
        return isFinished ? .finished : .boardCleared
    }
}

public protocol StartWordMatchUseCase: Sendable {
    /// Boards for one game. Throws `DomainError.emptyPool` when the levels give fewer than one board.
    func execute(levels: Set<TOPIKLevel>) async throws -> [WordMatchBoard]
}

/// Reads vocabulary, the review queue and mistakes. Writes nothing (ADR-016 D2).
public struct StartWordMatch: StartWordMatchUseCase {
    private let vocabulary: any VocabularyRepository
    private let schedules: any ReviewScheduleRepository
    private let attempts: any AttemptRepository
    private let shuffler: any Shuffler
    private let dates: any DateProvider

    public init(
        vocabulary: any VocabularyRepository,
        schedules: any ReviewScheduleRepository,
        attempts: any AttemptRepository,
        shuffler: any Shuffler = SystemShuffler(),
        dates: any DateProvider = SystemDateProvider()
    ) {
        self.vocabulary = vocabulary
        self.schedules = schedules
        self.attempts = attempts
        self.shuffler = shuffler
        self.dates = dates
    }

    public func execute(levels: Set<TOPIKLevel>) async throws -> [WordMatchBoard] {
        let items = try await vocabulary.items(matching: VocabularyFilter(levels: levels))
        let due = try await schedules.due(onOrBefore: dates.now(), limit: Int.max).map(\.target)
        let missed = MistakeDerivation.mistakes(from: try await attempts.allAttempts()).map(\.target)
        let ordered = WordMatchDeck.order(vocabulary: items, due: due, missed: missed, shuffler: shuffler)
        let boards = WordMatchDeck.boards(from: ordered, shuffler: shuffler)
        guard !boards.isEmpty else { throw DomainError.emptyPool }
        return boards
    }
}

/// Word Match not wired (tests and previews).
public struct NoWordMatch: StartWordMatchUseCase {
    public init() {}
    public func execute(levels: Set<TOPIKLevel>) async throws -> [WordMatchBoard] { throw DomainError.emptyPool }
}
