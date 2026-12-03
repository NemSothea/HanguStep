import Foundation

/// Speaking task types, modelled on the TOPIK Speaking questions that need no picture (ADR-014).
public enum SpeakingTaskType: String, Sendable, Codable, CaseIterable, Hashable {
    case answerQuestion
    case completeConversation
    case giveOpinion

    public var title: String {
        switch self {
        case .answerQuestion: return "Answer a question"
        case .completeConversation: return "Complete a conversation"
        case .giveOpinion: return "Give an opinion"
        }
    }
}

public enum SpeakingTaskTag: Sendable {}
public typealias SpeakingTaskID = ID<SpeakingTaskTag>

/// A word the learner is encouraged to use in the answer.
public struct SpeakingHint: Hashable, Sendable {
    public let korean: String
    /// Surface fragments that count as using the word, see `SpeakingText.contains`.
    public let match: [String]
    public let meaning: Gloss

    public init(korean: String, match: [String], meaning: Gloss) {
        self.korean = korean
        self.match = match
        self.meaning = meaning
    }
}

/// The grammar pattern a task asks the learner to try.
public struct SpeakingGrammarTarget: Hashable, Sendable {
    /// The pattern in the grammar library, when it has one.
    public let id: GrammarID?
    public let pattern: String
    public let match: [String]

    public init(id: GrammarID?, pattern: String, match: [String]) {
        self.id = id
        self.pattern = pattern
        self.match = match
    }
}

/// One speaking prompt with a model answer. Read-only content.
public struct SpeakingTask: Identifiable, Hashable, Sendable {
    public let id: SpeakingTaskID
    public let type: SpeakingTaskType
    public let level: TOPIKLevel
    public let prompt: String
    public let translation: Gloss
    /// The conversation the learner answers into, when the task has one.
    public let material: String?
    public let prepSeconds: Int
    public let answerSeconds: Int
    public let hints: [SpeakingHint]
    public let grammar: SpeakingGrammarTarget
    public let modelAnswer: String
    public let tips: Gloss

    public init(
        id: SpeakingTaskID, type: SpeakingTaskType, level: TOPIKLevel, prompt: String, translation: Gloss, material: String?,
        prepSeconds: Int, answerSeconds: Int, hints: [SpeakingHint], grammar: SpeakingGrammarTarget, modelAnswer: String, tips: Gloss
    ) {
        self.id = id
        self.type = type
        self.level = level
        self.prompt = prompt
        self.translation = translation
        self.material = material
        self.prepSeconds = prepSeconds
        self.answerSeconds = answerSeconds
        self.hints = hints
        self.grammar = grammar
        self.modelAnswer = modelAnswer
        self.tips = tips
    }
}

public enum SpeakingText {
    /// Precomposed Hangul syllables (가 to 힣) in the text.
    public static func syllableCount(_ text: String) -> Int {
        text.unicodeScalars.filter { (0xAC00...0xD7A3).contains($0.value) }.count
    }

    /// True when any fragment occurs in the text. Whitespace is ignored because a
    /// transcript's spacing is unreliable, and both sides are compared in NFD so a
    /// stem still matches when the next ending merges into its syllable (쉬 in 쉽니다).
    public static func contains(_ text: String, anyOf fragments: [String]) -> Bool {
        let haystack = scalars(text)
        return fragments.contains { fragment in
            let needle = scalars(fragment)
            guard !needle.isEmpty, needle.count <= haystack.count else { return false }
            return (0...(haystack.count - needle.count)).contains { start in
                haystack[start..<(start + needle.count)].elementsEqual(needle)
            }
        }
    }

    private static func scalars(_ text: String) -> [Unicode.Scalar] {
        text.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !$0.properties.isWhitespace }
    }
}

/// Compares a learner's answer with a rewritten version of it, sentence by sentence.
/// The differences are worked out here, never taken from a model's own list of
/// "corrections", which an on-device model fills with invented ones (ADR-014).
public enum SpeakingRewrite {
    public static func sentences(_ text: String) -> [String] {
        text.split(whereSeparator: { ".?!\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The sentences that changed, in order, with no reason attached. Nil when the two
    /// texts cannot be paired (a different number of sentences), empty when nothing changed.
    public static func changes(from original: String, to rewritten: String) -> [SpeakingFeedback.Correction]? {
        let before = sentences(original), after = sentences(rewritten)
        guard before.count == after.count else { return nil }
        return zip(before, after).compactMap { old, new in
            comparable(old) == comparable(new) ? nil : SpeakingFeedback.Correction(original: old, suggestion: new, reason: "")
        }
    }

    /// True when the rewrite says the same thing as the original, spacing aside.
    public static func isUnchanged(_ original: String, _ rewritten: String) -> Bool {
        sentences(original).map(comparable) == sentences(rewritten).map(comparable)
    }

    private static func comparable(_ sentence: String) -> String {
        String(sentence.precomposedStringWithCanonicalMapping.unicodeScalars.filter { !$0.properties.isWhitespace && $0 != "," })
    }
}

/// Feedback on one spoken answer, from an assistant provider. It carries no points:
/// the exam's scale depends on delivery, which a transcript cannot show (ADR-014).
public struct SpeakingFeedback: Hashable, Sendable, Codable {
    /// An offline rule result. `passed` is nil for information that is not pass or fail.
    public struct Check: Hashable, Sendable, Codable {
        public let name: String
        public let passed: Bool?
        public let comment: String

        public init(name: String, passed: Bool?, comment: String) {
            self.name = name
            self.passed = passed
            self.comment = comment
        }
    }

    /// How the answer compares with the level the learner chose.
    public enum Rating: String, Sendable, Codable, CaseIterable {
        case below, meets, exceeds
    }

    public struct Criterion: Hashable, Sendable, Codable {
        public let name: String
        public let rating: Rating
        public let comment: String

        public init(name: String, rating: Rating, comment: String) {
            self.name = name
            self.rating = rating
            self.comment = comment
        }
    }

    public enum Verdict: String, Sendable, Codable, CaseIterable {
        case belowTarget, atTarget, aboveTarget
    }

    public struct Correction: Hashable, Sendable, Codable {
        public let original: String
        public let suggestion: String
        public let reason: String

        public init(original: String, suggestion: String, reason: String) {
            self.original = original
            self.suggestion = suggestion
            self.reason = reason
        }
    }

    public let providerName: String
    public let language: GlossLanguage
    public var checks: [Check]
    public let criteria: [Criterion]
    /// Nil when the provider may not estimate a level (offline checks).
    public let verdict: Verdict?
    public let corrections: [Correction]
    /// The learner's own answer rewritten at the target level, when the provider can.
    public let improvedAnswer: String?
    public let summary: String
    /// Parts of the transcript the recogniser was unsure about. Empty when it was sure of
    /// everything; nil when clarity was not measured (no confidence reported, older saved answers).
    public var unclearPhrases: [String]?

    public init(
        providerName: String, language: GlossLanguage, checks: [Check], criteria: [Criterion], verdict: Verdict?,
        corrections: [Correction], improvedAnswer: String?, summary: String, unclearPhrases: [String]? = nil
    ) {
        self.unclearPhrases = unclearPhrases
        self.providerName = providerName
        self.language = language
        self.checks = checks
        self.criteria = criteria
        self.verdict = verdict
        self.corrections = corrections
        self.improvedAnswer = improvedAnswer
        self.summary = summary
    }
}

/// What a provider needs to review a spoken answer. Text only, never audio.
public struct SpeakingReviewRequest: Hashable, Sendable {
    public let task: SpeakingTask
    public let transcript: String
    public let speakingSeconds: Double
    /// The learner corrected the recognised text before asking for feedback.
    public let transcriptEdited: Bool
    public let language: GlossLanguage
    /// Parts the recogniser was unsure about; those no longer in the transcript are ignored.
    /// Nil when clarity was not measured.
    public let unclearPhrases: [String]?

    public init(task: SpeakingTask, transcript: String, speakingSeconds: Double, transcriptEdited: Bool, language: GlossLanguage, unclearPhrases: [String]? = nil) {
        self.unclearPhrases = unclearPhrases
        self.task = task
        self.transcript = transcript
        self.speakingSeconds = speakingSeconds
        self.transcriptEdited = transcriptEdited
        self.language = language
    }
}

/// A saved spoken answer: the recognised text, never the audio. Learner data,
/// synced with the rest of the learner store.
public struct SpeakingAttempt: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let taskID: SpeakingTaskID
    public var transcript: String
    /// The learner corrected the recognised text.
    public var transcriptEdited: Bool
    public let speakingSeconds: Double
    public let createdAt: Date
    public var feedback: SpeakingFeedback?

    public init(
        id: UUID = UUID(), taskID: SpeakingTaskID, transcript: String, transcriptEdited: Bool = false,
        speakingSeconds: Double, createdAt: Date, feedback: SpeakingFeedback? = nil
    ) {
        self.id = id
        self.taskID = taskID
        self.transcript = transcript
        self.transcriptEdited = transcriptEdited
        self.speakingSeconds = speakingSeconds
        self.createdAt = createdAt
        self.feedback = feedback
    }
}

public protocol SpeakingAttemptRepository: Sendable {
    func save(_ attempt: SpeakingAttempt) async throws
    /// Newest first.
    func attempts(for taskID: SpeakingTaskID) async throws -> [SpeakingAttempt]
    /// Newest first.
    func allAttempts() async throws -> [SpeakingAttempt]
}

public extension SpeakingAttemptRepository {
    /// The distinct topics of the latest attempts, newest first, for `PickSpeakingTask`.
    func recentTaskIDs(limit: Int = PickSpeakingTask.recentLimit) async throws -> [SpeakingTaskID] {
        var seen = Set<SpeakingTaskID>()
        return Array(try await allAttempts().map(\.taskID).filter { seen.insert($0).inserted }.prefix(limit))
    }
}

public protocol SpeakingTaskRepository: Sendable {
    func tasks() async throws -> [SpeakingTask]
}
