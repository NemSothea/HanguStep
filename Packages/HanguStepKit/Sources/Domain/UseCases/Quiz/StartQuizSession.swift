import Foundation

public protocol StartQuizSessionUseCase: Sendable {
    /// Builds and persists a new session. Throws `DomainError.emptyPool` when no valid question matches.
    func execute(_ configuration: QuizConfiguration) async throws -> QuizSessionSnapshot
}

public struct StartQuizSession: StartQuizSessionUseCase {
    private let questions: any QuestionRepository
    private let sessions: any StudySessionRepository
    private let attempts: any AttemptRepository
    private let schedules: any ReviewScheduleRepository
    private let settings: any LearnerSettingsRepository
    private let shuffler: any Shuffler
    private let ids: any IDGenerator
    private let dates: any DateProvider
    private let deviceName: String

    public init(
        questions: any QuestionRepository,
        sessions: any StudySessionRepository,
        attempts: any AttemptRepository,
        schedules: any ReviewScheduleRepository,
        settings: any LearnerSettingsRepository,
        shuffler: any Shuffler = SystemShuffler(),
        ids: any IDGenerator = UUIDGenerator(),
        dates: any DateProvider = SystemDateProvider(),
        deviceName: String
    ) {
        self.questions = questions
        self.sessions = sessions
        self.attempts = attempts
        self.schedules = schedules
        self.settings = settings
        self.shuffler = shuffler
        self.ids = ids
        self.dates = dates
        self.deviceName = deviceName
    }

    public func execute(_ configuration: QuizConfiguration) async throws -> QuizSessionSnapshot {
        let candidates = try await candidates(for: configuration)
        // Invalid content is excluded, never shown (PRD FR-Q8).
        let valid = candidates.filter(\.isValid)
        guard !valid.isEmpty else { throw DomainError.emptyPool }

        let chosen: [Question]
        switch configuration.pool {
        case .questions, .review:
            // Fixed lists keep their order: lesson order, or most overdue first.
            chosen = valid
        default:
            chosen = Array(shuffler.shuffle(valid).prefix(configuration.count))
        }

        let session = StudySession(
            id: StudySessionID(ids.next()),
            mode: configuration.mode ?? configuration.pool.mode,
            startedAt: dates.now(),
            questionIDs: chosen.map(\.id),
            deviceName: deviceName
        )
        try await sessions.save(session)
        let requested = configuration.pool.isFixedList ? chosen.count : configuration.count
        return QuizSessionSnapshot(session: session, questions: chosen, attempts: [], requestedCount: requested)
    }

    private func candidates(for configuration: QuizConfiguration) async throws -> [Question] {
        switch configuration.pool {
        case let .questions(ids):
            return try await questions.questions(ids: ids)
        case .mistakes:
            let targets = Set(MistakeDerivation.mistakes(from: try await attempts.allAttempts()).map(\.target))
            guard !targets.isEmpty else { return [] }
            let filter = QuestionFilter(levels: configuration.levels)
            return try await questions.questions(matching: filter).filter {
                guard let target = $0.learningTarget else { return false }
                return targets.contains(target)
            }
        case .review:
            return try await reviewCandidates()
        case .vocabulary, .grammar, .listening, .mixed:
            let filter = QuestionFilter(levels: configuration.levels, kinds: configuration.pool.kinds)
            return try await questions.questions(matching: filter)
        }
    }

    /// One question per due target, most overdue first, capped by the learner's
    /// daily review limit (PRD FR-R4). Which of a target's questions is asked is random.
    private func reviewCandidates() async throws -> [Question] {
        let limit = try await settings.load().reviewLimit
        let due = try await schedules.due(onOrBefore: dates.now(), limit: Int.max)
        guard !due.isEmpty else { return [] }
        var byTarget: [LearningTarget: [Question]] = [:]
        for question in try await questions.questions(matching: .all) where question.isValid {
            if let target = question.learningTarget { byTarget[target, default: []].append(question) }
        }
        // Targets whose content was retired do not consume a slot of the daily limit.
        return Array(due.compactMap { schedule in
            byTarget[schedule.target].flatMap { shuffler.shuffle($0).first }
        }.prefix(limit))
    }
}

extension QuizPool {
    var isFixedList: Bool {
        switch self {
        case .questions, .review: return true
        default: return false
        }
    }
}
