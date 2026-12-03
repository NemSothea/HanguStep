import Domain
@testable import OnDeviceAssistant
import XCTest
#if canImport(FoundationModels)
import FoundationModels
#endif

final class AppleOnDeviceProviderTests: XCTestCase {
    private let task = SpeakingTask(
        id: SpeakingTaskID("s.3.900"), type: .completeConversation, level: .level3, prompt: "남자가 되어 대답하십시오.",
        translation: Gloss(english: "q", khmer: "ស"), material: "여자: 여행은 어땠어요?", prepSeconds: 40, answerSeconds: 60,
        hints: [SpeakingHint(korean: "바다", match: ["바다"], meaning: Gloss(english: "sea", khmer: "ស")), SpeakingHint(korean: "사진", match: ["사진"], meaning: Gloss(english: "photo", khmer: "រ"))],
        grammar: SpeakingGrammarTarget(id: nil, pattern: "-아/어서", match: ["어서", "아서"]),
        modelAnswer: "m", tips: Gloss(english: "t", khmer: "ត")
    )
    private let answer = "저는 작년에 부산에 갔습니다. 친구가 같이 갔어요. 바다가 예쁘어서 사진을 많이 찍었습니다."

    private func request(_ transcript: String, language: GlossLanguage = .english) -> SpeakingReviewRequest {
        SpeakingReviewRequest(task: task, transcript: transcript, speakingSeconds: 30, transcriptEdited: false, language: language)
    }

    func testChangedSentencesComeFromTheComparisonAndNothingElseIsClaimed() async throws {
        let rewriter = FixedRewriter("저는 작년에 부산에 갔습니다. 친구가 같이 갔어요. 바다가 예뻐서 사진을 많이 찍었습니다.")
        let feedback = try await AppleOnDeviceProvider(rewriter: rewriter).reviewSpeaking(request(answer))
        XCTAssertEqual(feedback.providerName, "Apple Intelligence (on-device)")
        XCTAssertNil(feedback.verdict, "this model's level estimates were unreliable when measured")
        XCTAssertTrue(feedback.criteria.isEmpty)
        XCTAssertTrue(feedback.checks.isEmpty, "ReviewSpeaking adds the offline checks")
        XCTAssertEqual(feedback.corrections, [.init(original: "바다가 예쁘어서 사진을 많이 찍었습니다", suggestion: "바다가 예뻐서 사진을 많이 찍었습니다", reason: "")])
        XCTAssertEqual(feedback.improvedAnswer, "저는 작년에 부산에 갔습니다. 친구가 같이 갔어요. 바다가 예뻐서 사진을 많이 찍었습니다.")
        XCTAssertTrue(feedback.summary.contains("changed 1 sentence."), feedback.summary)
        XCTAssertTrue(feedback.summary.contains("can miss mistakes or be wrong"), feedback.summary)
        let asked = await rewriter.asked
        XCTAssertEqual(asked?.question, "남자가 되어 대답하십시오.\n여자: 여행은 어땠어요?", "the conversation line is part of the question")
        XCTAssertEqual(asked?.answer, answer)
    }

    func testAnUnchangedRewriteSaysNothingWasFoundAndShowsNoRewrite() async throws {
        let feedback = try await AppleOnDeviceProvider(rewriter: FixedRewriter(" " + answer + "\n")).reviewSpeaking(request(answer, language: .khmer))
        XCTAssertTrue(feedback.corrections.isEmpty)
        XCTAssertNil(feedback.improvedAnswer)
        XCTAssertEqual(feedback.language, .khmer)
        XCTAssertFalse(feedback.summary.contains("found nothing"), "the summary follows the gloss language")
        XCTAssertFalse(feedback.summary.isEmpty)
    }

    func testARewriteThatCannotBePairedIsShownWhole() async throws {
        let feedback = try await AppleOnDeviceProvider(rewriter: FixedRewriter("저는 작년에 친구와 같이 부산에 갔습니다. 바다가 예뻐서 사진을 많이 찍었습니다."))
            .reviewSpeaking(request(answer))
        XCTAssertTrue(feedback.corrections.isEmpty)
        XCTAssertNotNil(feedback.improvedAnswer)
        XCTAssertTrue(feedback.summary.contains("rewrote your answer"), feedback.summary)
    }

    func testUnusableRepliesAreRefused() async throws {
        let replies = [
            "", "   ", "Sure! Here is the corrected answer.",
            "네.",
            String(repeating: "여행은 정말 즐거웠고 다음에도 꼭 다시 가고 싶습니다. ", count: 6),
        ]
        for reply in replies {
            do {
                _ = try await AppleOnDeviceProvider(rewriter: FixedRewriter(reply)).reviewSpeaking(request(answer))
                XCTFail("accepted \(reply.prefix(20))")
            } catch let error as AssistantError {
                guard case .invalidResponse = error else { return XCTFail("\(error)") }
            }
        }
        do {
            _ = try await AppleOnDeviceProvider(rewriter: FixedRewriter(answer)).reviewSpeaking(request("  "))
            XCTFail("reviewed an empty transcript")
        } catch let error as AssistantError {
            guard case .invalidResponse = error else { return XCTFail("\(error)") }
        }
    }

    func testAShortAnswerMayGrowALittleButNotIntoAnEssay() {
        XCTAssertTrue(AppleOnDeviceProvider.isPlausible("저는 잠을 자요.", for: "자요."))
        XCTAssertFalse(AppleOnDeviceProvider.isPlausible(String(repeating: "저는 주말에 보통 집에서 쉽니다. ", count: 4), for: "자요."))
    }

    func testARewriterFailureIsPassedOn() async throws {
        do {
            _ = try await AppleOnDeviceProvider(rewriter: FailingRewriter()).reviewSpeaking(request(answer))
            XCTFail("no error")
        } catch let error as AssistantError {
            XCTAssertEqual(error, .unavailable("too long"))
        }
    }

    func testEverythingButSpeakingUsesTheBuiltInProvider() async throws {
        let provider = AppleOnDeviceProvider(rewriter: FailingRewriter())
        let writing = WritingTask(id: WritingTaskID("w"), type: .describeData, level: .level4, prompt: "p", material: "m", lengthRange: 200...300, modelAnswer: "a", tips: Gloss(english: "t", khmer: "ត"))
        let feedback = try await provider.reviewWriting(WritingReviewRequest(task: writing, answer: "짧은 글이에요.", language: .english))
        let builtIn = try await MockAssistantProvider().reviewWriting(WritingReviewRequest(task: writing, answer: "짧은 글이에요.", language: .english))
        XCTAssertEqual(feedback.criteria, builtIn.criteria)
        XCTAssertNil(feedback.estimatedScore)
    }

    func testStatusIsNeverAvailableWithoutTheFrameworkAndMapsEveryReason() {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            XCTAssertEqual(AppleOnDeviceModel.map(.available), .available)
            XCTAssertEqual(AppleOnDeviceModel.map(.unavailable(.deviceNotEligible)), .deviceNotEligible)
            XCTAssertEqual(AppleOnDeviceModel.map(.unavailable(.appleIntelligenceNotEnabled)), .turnedOff)
            XCTAssertEqual(AppleOnDeviceModel.map(.unavailable(.modelNotReady)), .notReady)
            XCTAssertEqual(AppleOnDeviceModel.provider() != nil, AppleOnDeviceModel.status() == .available)
        } else {
            XCTAssertEqual(AppleOnDeviceModel.status(), .unsupportedOS)
            XCTAssertNil(AppleOnDeviceModel.provider())
        }
        #else
        XCTAssertEqual(AppleOnDeviceModel.status(), .unsupportedOS)
        XCTAssertNil(AppleOnDeviceModel.provider())
        #endif
    }
}

private actor FixedRewriter: TranscriptRewriter {
    private let reply: String
    private(set) var asked: (question: String, answer: String)?
    init(_ reply: String) { self.reply = reply }
    func rewrite(question: String, answer: String) async throws -> String {
        asked = (question, answer)
        return reply
    }
}

private struct FailingRewriter: TranscriptRewriter {
    func rewrite(question: String, answer: String) async throws -> String { throw AssistantError.unavailable("too long") }
}
