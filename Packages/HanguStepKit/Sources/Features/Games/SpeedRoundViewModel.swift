import DesignSystem
import Domain
import Foundation
import Observation

/// What the learner picked on the Speed Round setup screen.
public struct SpeedRoundSetup: Hashable, Sendable {
    public var pool: QuizPool
    public var levels: Set<TOPIKLevel>
    public var timed: Bool

    public init(pool: QuizPool = .mixed, levels: Set<TOPIKLevel> = [], timed: Bool = true) {
        self.pool = pool
        self.levels = levels
        self.timed = timed
    }

    var configuration: QuizConfiguration {
        QuizConfiguration(
            pool: pool,
            levels: levels,
            count: timed ? SpeedRoundRules.timedQuestionCount : SpeedRoundRules.untimedQuestionCount,
            // Untimed rounds are plain quiz sessions: no clock to lose, so they may resume,
            // and they never compete for the timed personal best (ADR-016).
            mode: timed ? .speedRound : nil
        )
    }
}

public struct SpeedRoundResult: Hashable, Sendable {
    public let quiz: QuizResult
    public let score: SpeedRoundScore
    public let timed: Bool
    /// Best timed score before this round; nil when this is the first.
    public let previousBest: Int?

    /// Only timed rounds compete for the personal best.
    public var isNewBest: Bool { timed && score.points > (previousBest ?? 0) }
}

/// Drives one Speed Round (ADR-016). Answers go through the normal quiz use cases,
/// so they count for streak, goal, mistakes and SM-2 like any quiz answer.
@MainActor
@Observable
public final class SpeedRoundViewModel {
    public enum Phase: Equatable {
        case loading
        case playing(index: Int)
        case finished(SpeedRoundResult)
        case failed(message: String)
    }

    /// The answer just given, shown for `flashDuration` before the next question.
    public struct Flash: Equatable {
        public let questionID: QuestionID
        public let selectedOptionID: OptionID
        public let correctOptionID: OptionID
        public var isCorrect: Bool { selectedOptionID == correctOptionID }
    }

    public private(set) var phase: Phase = .loading
    public private(set) var score = SpeedRoundScore()
    public private(set) var flash: Flash?
    /// Seconds left in a timed round; nil when untimed.
    public private(set) var remaining: TimeInterval?
    public private(set) var previousBest: Int?

    public let setup: SpeedRoundSetup
    private let start: any StartQuizSessionUseCase
    private let submit: any SubmitAnswerUseCase
    private let finish: any FinishQuizSessionUseCase
    private let best: any LoadSpeedRoundBestUseCase
    private let dates: any DateProvider
    private let flashDuration: Duration
    private var snapshot: QuizSessionSnapshot?
    private var clock: SpeedRoundClock?
    private var questionShownAt = Date.distantPast
    private var isSubmitting = false

    init(setup: SpeedRoundSetup, dependencies: AppDependencies, dates: any DateProvider = SystemDateProvider(), flashDuration: Duration = .milliseconds(400)) {
        self.setup = setup
        start = dependencies.startQuiz
        submit = dependencies.submitAnswer
        finish = dependencies.finishQuiz
        best = dependencies.speedRoundBest
        self.dates = dates
        self.flashDuration = flashDuration
    }

    public var currentQuestion: Question? {
        guard case let .playing(index) = phase, let snapshot, index < snapshot.questions.count else { return nil }
        return snapshot.questions[index]
    }

    public var isPlaying: Bool {
        if case .playing = phase { return true }
        return false
    }

    /// "7 of 20" for an untimed round.
    public var progressText: String {
        guard !setup.timed, case let .playing(index) = phase, let snapshot else { return "" }
        return "\(index + 1) of \(snapshot.questions.count)"
    }

    public func load() async {
        guard case .loading = phase else { return }
        do {
            // A failed best lookup must not block play; the result just shows no comparison.
            previousBest = try? await best.execute()
            let loaded = try await start.execute(setup.configuration)
            snapshot = loaded
            if setup.timed {
                clock = SpeedRoundClock(startedAt: dates.now())
                remaining = SpeedRoundRules.duration
            }
            show(index: 0)
        } catch {
            phase = .failed(message: error.localizedDescription)
        }
    }

    /// Answers the current question at once (no Check step), flashes the result,
    /// then moves on, or ends the round if time ran out meanwhile.
    public func answer(_ optionID: OptionID) async {
        guard case let .playing(index) = phase, let snapshot, flash == nil, !isSubmitting else { return }
        let question = snapshot.questions[index]
        isSubmitting = true
        do {
            let feedback = try await submit.execute(
                session: snapshot.session,
                question: question,
                selectedOptionID: optionID,
                responseTime: dates.now().timeIntervalSince(questionShownAt)
            )
            isSubmitting = false
            score.record(isCorrect: feedback.isCorrect)
            flash = Flash(questionID: question.id, selectedOptionID: optionID, correctOptionID: feedback.correctOptionID)
            try? await Task.sleep(for: flashDuration)
            flash = nil
        } catch DomainError.duplicateSubmission {
            // Already recorded (for example a double tap). Move on without scoring twice.
            isSubmitting = false
        } catch {
            isSubmitting = false
            phase = .failed(message: error.localizedDescription)
            return
        }
        guard case .playing = phase else { return }
        if isTimeUp || index + 1 >= snapshot.questions.count {
            await end()
        } else {
            show(index: index + 1)
        }
    }

    /// Called about four times a second by the view. Ends a timed round at zero.
    /// While an answer is being saved or flashed, `answer` ends the round instead,
    /// so the answer is kept; the question on screen at zero is never recorded.
    public func tick() async {
        guard case .playing = phase, let clock else { return }
        remaining = clock.remaining(at: dates.now())
        if isTimeUp, flash == nil, !isSubmitting {
            await end()
        }
    }

    /// Finishes the round: on time, when questions run out, or when the learner ends it.
    public func end() async {
        guard case .playing = phase, let snapshot else { return }
        if clock != nil { remaining = clock?.remaining(at: dates.now()) }
        do {
            let quiz = try await finish.execute(sessionID: snapshot.session.id)
            phase = .finished(SpeedRoundResult(quiz: quiz, score: score, timed: setup.timed, previousBest: previousBest))
        } catch {
            phase = .failed(message: error.localizedDescription)
        }
    }

    public func optionState(for option: QuestionOption) -> OptionState {
        guard let flash, flash.questionID == currentQuestion?.id else { return .idle }
        if option.id == flash.correctOptionID { return .correct }
        if option.id == flash.selectedOptionID { return .incorrect }
        return .dimmed
    }

    private var isTimeUp: Bool {
        guard let clock else { return false }
        return clock.isOver(at: dates.now())
    }

    private func show(index: Int) {
        questionShownAt = dates.now()
        phase = .playing(index: index)
    }
}
