import Foundation

/// Speed Round rules (ADR-016): answer as many questions as possible in 60 seconds.
/// Every answer is a normal quiz attempt; only the score is game-specific, and it
/// is never stored: it is recomputed from the session's attempts.
public enum SpeedRoundRules {
    public static let duration: TimeInterval = 60
    /// Questions frozen into a timed session: more than anyone answers in 60 s.
    /// A small pool gives fewer; the round then ends when they run out.
    public static let timedQuestionCount = 60
    /// Questions in an untimed round ("Timed games" off), stored with mode `.quiz`.
    public static let untimedQuestionCount = 20
    public static let pointsPerCorrect = 10

    /// Multiplier for an answer that brings the run of correct answers to `streak`:
    /// ×2 from the 5th in a row, ×3 from the 10th.
    public static func multiplier(forStreak streak: Int) -> Int {
        switch streak {
        case 10...: return 3
        case 5...: return 2
        default: return 1
        }
    }

    /// Only timed rounds are stored as `.speedRound`; an untimed round is an
    /// ordinary quiz session. So the personal best compares timed rounds only.
    public static func isTimed(_ session: StudySession) -> Bool {
        session.mode == .speedRound
    }
}

/// Running score of one round. Pure: the same answers in the same order give the same score.
public struct SpeedRoundScore: Hashable, Sendable {
    public private(set) var points = 0
    public private(set) var answered = 0
    public private(set) var correct = 0
    /// Correct answers in a row, ending with the latest answer.
    public private(set) var streak = 0
    public private(set) var bestStreak = 0

    public init() {}

    /// Applies one answer and returns the points it earned.
    @discardableResult
    public mutating func record(isCorrect: Bool) -> Int {
        answered += 1
        guard isCorrect else {
            streak = 0
            return 0
        }
        correct += 1
        streak += 1
        bestStreak = max(bestStreak, streak)
        let earned = SpeedRoundRules.pointsPerCorrect * SpeedRoundRules.multiplier(forStreak: streak)
        points += earned
        return earned
    }

    /// Multiplier the next correct answer will earn.
    public var nextMultiplier: Int { SpeedRoundRules.multiplier(forStreak: streak + 1) }

    /// Recomputes a round's score from its stored attempts, in answer order.
    public static func replay(_ attempts: [Attempt]) -> SpeedRoundScore {
        var score = SpeedRoundScore()
        for attempt in attempts.sorted(by: { $0.answeredAt < $1.answeredAt }) {
            score.record(isCorrect: attempt.isCorrect)
        }
        return score
    }
}

/// Time left in a timed round. Pure, driven by an injected "now".
public struct SpeedRoundClock: Hashable, Sendable {
    public let startedAt: Date
    public let duration: TimeInterval

    public init(startedAt: Date, duration: TimeInterval = SpeedRoundRules.duration) {
        self.startedAt = startedAt
        self.duration = duration
    }

    public func remaining(at now: Date) -> TimeInterval {
        max(0, duration - now.timeIntervalSince(startedAt))
    }

    public func isOver(at now: Date) -> Bool { remaining(at: now) <= 0 }
}

public protocol LoadSpeedRoundBestUseCase: Sendable {
    /// Highest score of any finished timed round, or nil when there is none.
    func execute() async throws -> Int?
}

/// Personal best, derived from stored sessions and attempts (ADR-016 D1, D3).
public struct LoadSpeedRoundBest: LoadSpeedRoundBestUseCase {
    private let sessions: any StudySessionRepository
    private let attempts: any AttemptRepository

    public init(sessions: any StudySessionRepository, attempts: any AttemptRepository) {
        self.sessions = sessions
        self.attempts = attempts
    }

    public func execute() async throws -> Int? {
        let rounds = try await sessions.sessions(limit: Int.max).filter { $0.isFinished && SpeedRoundRules.isTimed($0) }
        var best: Int?
        for round in rounds {
            let points = SpeedRoundScore.replay(try await attempts.attempts(inSession: round.id)).points
            best = max(best ?? 0, points)
        }
        return best
    }
}

/// No personal best (tests and previews that do not exercise games).
public struct NoSpeedRoundBest: LoadSpeedRoundBestUseCase {
    public init() {}
    public func execute() async throws -> Int? { nil }
}
