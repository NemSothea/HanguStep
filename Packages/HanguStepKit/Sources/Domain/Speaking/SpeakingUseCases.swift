import Foundation

public protocol PickSpeakingTaskUseCase: Sendable {
    /// A random task at the level, of the type when one is given, avoiding `recent`.
    /// Throws `DomainError.emptyPool` when no task matches the level and type.
    func execute(level: TOPIKLevel, type: SpeakingTaskType?, recent: [SpeakingTaskID]) async throws -> SpeakingTask
}

public struct PickSpeakingTask: PickSpeakingTaskUseCase {
    /// How many of the learner's latest topics callers should pass as `recent`.
    public static let recentLimit = 5

    private let tasks: any SpeakingTaskRepository
    private let shuffler: any Shuffler

    public init(tasks: any SpeakingTaskRepository, shuffler: any Shuffler = SystemShuffler()) {
        self.tasks = tasks
        self.shuffler = shuffler
    }

    public func execute(level: TOPIKLevel, type: SpeakingTaskType? = nil, recent: [SpeakingTaskID] = []) async throws -> SpeakingTask {
        let pool = try await tasks.tasks().filter { $0.level == level && (type == nil || $0.type == type) }
        let excluded = Set(recent)
        let fresh = pool.filter { !excluded.contains($0.id) }
        // A pool smaller than the recent list would otherwise never yield a topic.
        guard let task = shuffler.shuffle(fresh.isEmpty ? pool : fresh).first else { throw DomainError.emptyPool }
        return task
    }
}

public protocol SaveSpeakingAttemptUseCase: Sendable {
    /// Stores the transcript with its offline checks and returns it; a blank transcript is rejected.
    /// With `revising`, the same attempt is updated (a corrected transcript) instead of adding one,
    /// and its unclear parts are kept.
    func execute(task: SpeakingTask, transcript: String, transcriptEdited: Bool, speakingSeconds: Double, language: GlossLanguage, unclearPhrases: [String]?, revising: SpeakingAttempt?) async throws -> SpeakingAttempt
}

public extension SaveSpeakingAttemptUseCase {
    func execute(task: SpeakingTask, transcript: String, transcriptEdited: Bool, speakingSeconds: Double, language: GlossLanguage, unclearPhrases: [String]? = nil) async throws -> SpeakingAttempt {
        try await execute(task: task, transcript: transcript, transcriptEdited: transcriptEdited, speakingSeconds: speakingSeconds, language: language, unclearPhrases: unclearPhrases, revising: nil)
    }

    func execute(task: SpeakingTask, transcript: String, transcriptEdited: Bool, speakingSeconds: Double, language: GlossLanguage, revising: SpeakingAttempt?) async throws -> SpeakingAttempt {
        try await execute(task: task, transcript: transcript, transcriptEdited: transcriptEdited, speakingSeconds: speakingSeconds, language: language, unclearPhrases: nil, revising: revising)
    }
}

public struct SaveSpeakingAttempt: SaveSpeakingAttemptUseCase {
    private let attempts: any SpeakingAttemptRepository
    private let dates: any DateProvider

    public init(attempts: any SpeakingAttemptRepository, dates: any DateProvider) {
        self.attempts = attempts
        self.dates = dates
    }

    public func execute(task: SpeakingTask, transcript: String, transcriptEdited: Bool, speakingSeconds: Double, language: GlossLanguage, unclearPhrases: [String]?, revising: SpeakingAttempt?) async throws -> SpeakingAttempt {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainError.emptyAnswer }
        let seconds = revising?.speakingSeconds ?? max(speakingSeconds, 0)
        // A correction keeps what the recogniser said about the recording.
        let unclear = revising.map { $0.feedback?.unclearPhrases } ?? unclearPhrases
        let request = SpeakingReviewRequest(task: task, transcript: trimmed, speakingSeconds: seconds, transcriptEdited: transcriptEdited, language: language, unclearPhrases: unclear)
        // The offline checks need no provider, so every saved attempt has them (ADR-014).
        let checked = try await MockAssistantProvider().reviewSpeaking(request)
        var attempt = revising ?? SpeakingAttempt(taskID: task.id, transcript: trimmed, speakingSeconds: seconds, createdAt: dates.now())
        attempt.transcript = trimmed
        attempt.transcriptEdited = transcriptEdited
        // A corrected transcript makes any earlier review stale, so only the fresh checks are kept.
        attempt.feedback = checked
        try await attempts.save(attempt)
        return attempt
    }
}

public protocol ReviewSpeakingUseCase: Sendable {
    /// Reviews a saved attempt with the configured assistant and stores the feedback on it.
    func execute(attempt: SpeakingAttempt, task: SpeakingTask, language: GlossLanguage) async throws -> SpeakingAttempt
}

public struct ReviewSpeaking: ReviewSpeakingUseCase {
    private let providers: any AssistantProviderSource
    private let attempts: any SpeakingAttemptRepository

    public init(providers: any AssistantProviderSource, attempts: any SpeakingAttemptRepository) {
        self.providers = providers
        self.attempts = attempts
    }

    public func execute(attempt: SpeakingAttempt, task: SpeakingTask, language: GlossLanguage) async throws -> SpeakingAttempt {
        let provider = try await providers.currentProvider()
        let request = SpeakingReviewRequest(
            task: task, transcript: attempt.transcript, speakingSeconds: attempt.speakingSeconds,
            transcriptEdited: attempt.transcriptEdited, language: language, unclearPhrases: attempt.feedback?.unclearPhrases
        )
        var feedback = try await provider.reviewSpeaking(request)
        // The offline checks and the unclear parts are always kept, whichever provider wrote the rest.
        let offline = try await MockAssistantProvider().reviewSpeaking(request)
        if feedback.checks.isEmpty { feedback.checks = offline.checks }
        feedback.unclearPhrases = offline.unclearPhrases
        var reviewed = attempt
        reviewed.feedback = feedback
        try await attempts.save(reviewed)
        return reviewed
    }
}
