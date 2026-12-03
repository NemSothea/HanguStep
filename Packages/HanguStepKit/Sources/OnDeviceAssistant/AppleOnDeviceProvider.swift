import Domain
import Foundation

/// Produces a corrected version of a learner's Korean answer. The seam that keeps
/// `AppleOnDeviceProvider` testable without the model.
public protocol TranscriptRewriter: Sendable {
    func rewrite(question: String, answer: String) async throws -> String
}

/// Speaking feedback from Apple's on-device model (ADR-014): free, offline, nothing leaves the device.
///
/// It only asks the model to rewrite the answer and works out the changed sentences itself.
/// Measured on this model, its own list of corrections, its reasons and its level estimates
/// were unreliable, so none of those are requested or shown: no reasons, no ratings, no verdict.
/// Explanations, practice questions and writing checks are delegated to the built-in provider.
public struct AppleOnDeviceProvider: AssistantProvider {
    public let name = "Apple Intelligence (on-device)"
    private let rewriter: any TranscriptRewriter
    private let builtIn = MockAssistantProvider()

    public init(rewriter: any TranscriptRewriter) {
        self.rewriter = rewriter
    }

    public func explain(_ request: ExplanationRequest) async throws -> AssistantExplanation {
        try await builtIn.explain(request)
    }

    public func generate(_ request: PracticeRequest) async throws -> [DraftQuestion] {
        try await builtIn.generate(request)
    }

    public func reviewWriting(_ request: WritingReviewRequest) async throws -> WritingFeedback {
        try await builtIn.reviewWriting(request)
    }

    public func reviewSpeaking(_ request: SpeakingReviewRequest) async throws -> SpeakingFeedback {
        let answer = request.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { throw AssistantError.invalidResponse("nothing to review") }
        var question = request.task.prompt
        if let material = request.task.material { question += "\n" + material }
        let rewritten = try await rewriter.rewrite(question: question, answer: answer).trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isPlausible(rewritten, for: answer) else {
            throw AssistantError.invalidResponse("the on-device model did not return a usable rewrite")
        }
        let khmer = request.language == .khmer
        let caution = khmer
            ? "គំរូលើឧបករណ៍អាចមើលរំលងកំហុស ឬកែខុស។ សូមប្រៀបធៀបជាមួយចម្លើយគំរូ។"
            : "The on-device model can miss mistakes or be wrong. Compare with the model answer."
        if SpeakingRewrite.isUnchanged(answer, rewritten) {
            let nothing = khmer ? "គំរូលើឧបករណ៍រកមិនឃើញអ្វីដែលត្រូវកែទេ។" : "The on-device model found nothing to fix."
            return feedback(request, corrections: [], improved: nil, summary: "\(nothing) \(caution)")
        }
        // Nil when the sentences cannot be paired: then only the whole rewrite is shown.
        let changes = SpeakingRewrite.changes(from: answer, to: rewritten) ?? []
        let count = changes.count
        let changed: String
        if count == 0 {
            changed = khmer ? "គំរូលើឧបករណ៍បានសរសេរចម្លើយរបស់អ្នកឡើងវិញ។" : "The on-device model rewrote your answer."
        } else {
            changed = khmer ? "គំរូលើឧបករណ៍បានកែ \(count) ប្រយោគ។" : "The on-device model changed \(count) sentence\(count == 1 ? "" : "s")."
        }
        return feedback(request, corrections: changes, improved: rewritten, summary: "\(changed) \(caution)")
    }

    private func feedback(_ request: SpeakingReviewRequest, corrections: [SpeakingFeedback.Correction], improved: String?, summary: String) -> SpeakingFeedback {
        // `checks` is left empty: `ReviewSpeaking` fills in the offline checks.
        SpeakingFeedback(providerName: name, language: request.language, checks: [], criteria: [], verdict: nil, corrections: corrections, improvedAnswer: improved, summary: summary)
    }

    /// Rejects an empty reply, one with no Korean, and one whose length shows the model
    /// answered the question itself or cut the answer short instead of correcting it.
    static func isPlausible(_ rewritten: String, for answer: String) -> Bool {
        let before = SpeakingText.syllableCount(answer), after = SpeakingText.syllableCount(rewritten)
        guard after > 0 else { return false }
        guard before >= 8 else { return after <= 24 }
        return Double(after) >= Double(before) * 0.6 && Double(after) <= Double(before) * 1.5
    }
}
