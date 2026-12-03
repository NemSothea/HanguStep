import Foundation

/// A practice score out of 100 from what the app can measure offline (ADR-014
/// amendment 4). It is not a TOPIK score: it cannot judge whether the Korean is
/// correct or the answer fits the question. It is computed from the saved attempt and
/// its topic, never stored.
public struct SpeakingPracticeScore: Hashable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case time, hintWords, targetGrammar, clarity

        public var title: String {
            switch self {
            case .time: "Time"
            case .hintWords: "Hint words"
            case .targetGrammar: "Grammar"
            case .clarity: "Clarity"
            }
        }
    }

    public struct Part: Hashable, Sendable {
        public let kind: Kind
        /// Nil when the part could not be measured (no confidence from the recogniser).
        public let points: Int?
        public static let outOf = 25
    }

    public let parts: [Part]

    /// 0...100 over the parts that were measured, so an unmeasured part neither helps nor hurts.
    public var total: Int {
        let measured = parts.compactMap(\.points)
        guard !measured.isEmpty else { return 0 }
        return Int((Double(measured.reduce(0, +)) / Double(measured.count * Part.outOf) * 100).rounded())
    }

    /// - Parameter unclearPhrases: nil when the recogniser reported no confidence.
    public init(task: SpeakingTask, transcript: String, speakingSeconds: Double, unclearPhrases: [String]?) {
        let syllables = SpeakingText.syllableCount(transcript)
        guard syllables > 0 else {
            parts = Kind.allCases.map { Part(kind: $0, points: $0 == .clarity && unclearPhrases == nil ? nil : 0) }
            return
        }
        func share(_ value: Double) -> Int { Int((min(max(value, 0), 1) * Double(Part.outOf)).rounded()) }

        // Full marks from half of the answer time, like the "Time used" check.
        let time = task.answerSeconds > 0 ? share(speakingSeconds * 2 / Double(task.answerSeconds)) : Part.outOf
        let used = task.hints.filter { SpeakingText.contains(transcript, anyOf: $0.match) }.count
        let hints = task.hints.isEmpty ? Part.outOf : share(Double(used) / Double(task.hints.count))
        let grammar = SpeakingText.contains(transcript, anyOf: task.grammar.match) ? Part.outOf : 0
        let clarity: Int? = unclearPhrases.map { phrases in
            let unclear = phrases.filter { transcript.contains($0) }.reduce(0) { $0 + SpeakingText.syllableCount($1) }
            return share(1 - Double(unclear) / Double(syllables))
        }
        parts = [
            Part(kind: .time, points: time), Part(kind: .hintWords, points: hints),
            Part(kind: .targetGrammar, points: grammar), Part(kind: .clarity, points: clarity),
        ]
    }

    public init(task: SpeakingTask, attempt: SpeakingAttempt) {
        self.init(task: task, transcript: attempt.transcript, speakingSeconds: attempt.speakingSeconds, unclearPhrases: attempt.feedback?.unclearPhrases)
    }
}
