import DesignSystem
import Domain
import Foundation
import Observation

public struct WordMatchSetup: Hashable, Sendable {
    public var levels: Set<TOPIKLevel>
    public var meaning: WordMatchMeaning
    public var timed: Bool

    public init(levels: Set<TOPIKLevel> = [], meaning: WordMatchMeaning = .both, timed: Bool = true) {
        self.levels = levels
        self.meaning = meaning
        self.timed = timed
    }
}

public struct WordMatchResult: Hashable, Sendable {
    public let pairsMatched: Int
    public let firstTryMatches: Int
    public let misses: Int
    public let boardsCleared: Int
    public let duration: TimeInterval
    public let timed: Bool

    public var firstTryAccuracy: Double { pairsMatched == 0 ? 0 : Double(firstTryMatches) / Double(pairsMatched) }
}

/// Drives one Word Match game (ADR-016). Practice only: it reads the deck once
/// and records nothing (decision D2 option A).
@MainActor
@Observable
public final class WordMatchViewModel {
    public enum Phase: Equatable {
        case loading
        case playing
        case finished(WordMatchResult)
        case failed(message: String)
    }

    public enum TileState: Equatable {
        case idle, selected, wrong, matched
    }

    public private(set) var phase: Phase = .loading
    public private(set) var game = WordMatchGame(boards: [])
    public private(set) var selectedWord: VocabularyID?
    public private(set) var selectedMeaning: VocabularyID?
    /// The wrong pair just tried, shown for `missDuration`.
    public private(set) var lastMiss: (word: VocabularyID, meaning: VocabularyID)?
    /// Seconds left when timed, seconds elapsed when untimed.
    public private(set) var clockSeconds: TimeInterval = 0

    public let setup: WordMatchSetup
    private let start: any StartWordMatchUseCase
    private let dates: any DateProvider
    private let missDuration: Duration
    private var startedAt = Date.distantPast
    private var missToken = 0

    init(setup: WordMatchSetup, dependencies: AppDependencies, dates: any DateProvider = SystemDateProvider(), missDuration: Duration = .milliseconds(500)) {
        self.setup = setup
        start = dependencies.startWordMatch
        self.dates = dates
        self.missDuration = missDuration
    }

    public var isPlaying: Bool { phase == .playing }
    public var board: WordMatchBoard? { game.currentBoard }

    public func load() async {
        guard case .loading = phase else { return }
        do {
            game = WordMatchGame(boards: try await start.execute(levels: setup.levels))
            startedAt = dates.now()
            clockSeconds = setup.timed ? WordMatchRules.duration : 0
            phase = .playing
        } catch DomainError.emptyPool {
            phase = .failed(message: String(localized: "Not enough words at these levels. Choose more levels."))
        } catch {
            phase = .failed(message: error.localizedDescription)
        }
    }

    public func tapWord(_ id: VocabularyID) {
        guard isPlaying, !game.matched.contains(id) else { return }
        selectedWord = selectedWord == id ? nil : id
        tryPair()
    }

    public func tapMeaning(_ id: VocabularyID) {
        guard isPlaying, !game.matched.contains(id) else { return }
        selectedMeaning = selectedMeaning == id ? nil : id
        tryPair()
    }

    /// Called about four times a second by the view.
    public func tick() {
        guard isPlaying else { return }
        let elapsed = dates.now().timeIntervalSince(startedAt)
        if setup.timed {
            clockSeconds = max(0, WordMatchRules.duration - elapsed)
            if clockSeconds <= 0 { end() }
        } else {
            clockSeconds = elapsed
        }
    }

    public func end() {
        guard isPlaying else { return }
        let elapsed = dates.now().timeIntervalSince(startedAt)
        phase = .finished(WordMatchResult(
            pairsMatched: game.pairsMatched,
            firstTryMatches: game.firstTryMatches,
            misses: game.misses,
            boardsCleared: game.boardsCleared,
            duration: setup.timed ? min(elapsed, WordMatchRules.duration) : elapsed,
            timed: setup.timed
        ))
    }

    public func wordState(_ id: VocabularyID) -> TileState {
        if game.matched.contains(id) { return .matched }
        if lastMiss?.word == id { return .wrong }
        return selectedWord == id ? .selected : .idle
    }

    public func meaningState(_ id: VocabularyID) -> TileState {
        if game.matched.contains(id) { return .matched }
        if lastMiss?.meaning == id { return .wrong }
        return selectedMeaning == id ? .selected : .idle
    }

    /// Tile text for the chosen meaning language.
    public func meaningText(_ pair: WordMatchPair) -> String {
        switch setup.meaning {
        case .khmer: return pair.meaning.khmer
        case .english: return pair.meaning.english
        case .both: return "\(pair.meaning.english)\n\(pair.meaning.khmer)"
        }
    }

    private func tryPair() {
        guard let word = selectedWord, let meaning = selectedMeaning else { return }
        selectedWord = nil
        selectedMeaning = nil
        guard let outcome = game.pair(word: word, meaning: meaning) else { return }
        switch outcome {
        case .missed:
            lastMiss = (word, meaning)
            missToken += 1
            let token = missToken
            let duration = missDuration
            Task { [weak self] in
                try? await Task.sleep(for: duration)
                guard let self, self.missToken == token else { return }
                self.lastMiss = nil
            }
        case .matched, .boardCleared:
            lastMiss = nil
        case .finished:
            lastMiss = nil
            end()
        }
    }
}
