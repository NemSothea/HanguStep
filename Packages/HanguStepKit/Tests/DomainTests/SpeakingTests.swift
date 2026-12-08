@testable import Domain
import XCTest

final class SpeakingTests: XCTestCase {
    private func task(_ id: String, level: TOPIKLevel = .level3, type: SpeakingTaskType = .answerQuestion, answerSeconds: Int = 30) -> SpeakingTask {
        SpeakingTask(
            id: SpeakingTaskID(id), type: type, level: level, prompt: "p", translation: Gloss(english: "p", khmer: "ព"), material: nil,
            prepSeconds: 20, answerSeconds: answerSeconds,
            hints: [
                SpeakingHint(korean: "쉬다", match: ["쉬"], meaning: Gloss(english: "to rest", khmer: "សម្រាក")),
                SpeakingHint(korean: "주말", match: ["주말"], meaning: Gloss(english: "weekend", khmer: "ចុងសប្តាហ៍")),
                SpeakingHint(korean: "스트레스", match: ["스트레스"], meaning: Gloss(english: "stress", khmer: "ស្ត្រេស")),
            ],
            grammar: SpeakingGrammarTarget(id: GrammarID("grammar.0303"), pattern: "-기 때문에", match: ["기때문에"]),
            modelAnswer: "m", tips: Gloss(english: "t", khmer: "ត")
        )
    }

    // MARK: Text

    func testSyllableCountIgnoresSpacesPunctuationAndLatin() {
        XCTAssertEqual(SpeakingText.syllableCount("저는 주말에 TV를 봅니다. 3시간!"), 11)
        XCTAssertEqual(SpeakingText.syllableCount(""), 0)
    }

    func testFragmentMatchesWhenTheEndingMergesIntoTheStemSyllable() {
        XCTAssertTrue(SpeakingText.contains("집에서 푹 쉽니다", anyOf: ["쉬"]), "쉬 + ㅂ니다")
        XCTAssertTrue(SpeakingText.contains("내일은 쉴 거예요", anyOf: ["쉬"]))
        XCTAssertFalse(SpeakingText.contains("집에서 잡니다", anyOf: ["쉬"]))
    }

    func testFragmentMatchIgnoresSpacingOnBothSides() {
        XCTAssertTrue(SpeakingText.contains("시간이 없기때문에 못 갑니다", anyOf: ["기 때문에"]))
        XCTAssertTrue(SpeakingText.contains("시간이 없기 때문에 못 갑니다", anyOf: ["기때문에"]))
    }

    func testFragmentMatchNeedsOneOfTheFragmentsAndIgnoresEmptyOnes() {
        XCTAssertTrue(SpeakingText.contains("조금 매웠지만", anyOf: ["맵", "매웠"]))
        XCTAssertFalse(SpeakingText.contains("조금 매웠지만", anyOf: ["맵", "매운"]))
        XCTAssertFalse(SpeakingText.contains("무엇이든", anyOf: ["", " "]))
        XCTAssertFalse(SpeakingText.contains("", anyOf: ["쉬"]))
        XCTAssertFalse(SpeakingText.contains("쉬", anyOf: []))
    }

    func testLeadingConsonantNeverMatchesAFinalConsonant() {
        // 닭 ends in ㄱ; a fragment starting with ㄱ must not match across it.
        XCTAssertFalse(SpeakingText.contains("닭", anyOf: ["가"]))
    }

    // MARK: Picking a topic

    func testPickRespectsLevelAndType() async throws {
        let pool = [task("s.3.001"), task("s.3.002", type: .completeConversation), task("s.4.001", level: .level4, type: .giveOpinion)]
        let pick = PickSpeakingTask(tasks: StaticTasks(tasks: pool), shuffler: IdentityShuffler())
        for _ in 0..<5 {
            let chosen = try await PickSpeakingTask(tasks: StaticTasks(tasks: pool)).execute(level: .level4)
            XCTAssertEqual(chosen.id.rawValue, "s.4.001", "level 3 tasks are never offered for level 4")
        }
        let conversation = try await pick.execute(level: .level3, type: .completeConversation)
        XCTAssertEqual(conversation.id.rawValue, "s.3.002")
        let any = try await pick.execute(level: .level3)
        XCTAssertEqual(any.id.rawValue, "s.3.001")
    }

    func testLevelFivePicksNeverReturnAnotherLevel() async throws {
        let pool = [task("s.3.001"), task("s.4.001", level: .level4), task("s.5.001", level: .level5), task("s.5.002", level: .level5), task("s.6.001", level: .level6)]
        let pick = PickSpeakingTask(tasks: StaticTasks(tasks: pool))
        for _ in 0..<20 {
            let chosen = try await pick.execute(level: .level5)
            XCTAssertEqual(chosen.level, .level5, chosen.id.rawValue)
        }
    }

    func testPickSkipsRecentTopics() async throws {
        let pool = (1...4).map { task("s.3.00\($0)") }
        let pick = PickSpeakingTask(tasks: StaticTasks(tasks: pool), shuffler: IdentityShuffler())
        let chosen = try await pick.execute(level: .level3, recent: [SpeakingTaskID("s.3.001"), SpeakingTaskID("s.3.002")])
        XCTAssertEqual(chosen.id.rawValue, "s.3.003")
    }

    func testPickStillAnswersWhenEveryTopicIsRecent() async throws {
        let pool = (1...3).map { task("s.3.00\($0)") }
        let pick = PickSpeakingTask(tasks: StaticTasks(tasks: pool), shuffler: IdentityShuffler())
        let chosen = try await pick.execute(level: .level3, recent: pool.map(\.id))
        XCTAssertEqual(chosen.id.rawValue, "s.3.001")
    }

    func testPickThrowsWhenNothingMatchesTheFilter() async throws {
        let pick = PickSpeakingTask(tasks: StaticTasks(tasks: [task("s.3.001")]))
        do {
            _ = try await pick.execute(level: .level4)
            XCTFail("picked a task from an empty pool")
        } catch let error as DomainError {
            XCTAssertEqual(error, .emptyPool)
        }
    }

    func testTwentyRandomPicksNeverRepeatTheLastFive() async throws {
        let pool = (1...8).map { task("s.3.00\($0)") }
        let pick = PickSpeakingTask(tasks: StaticTasks(tasks: pool))
        var history: [SpeakingTaskID] = []
        for _ in 0..<20 {
            let recent = Array(history.suffix(PickSpeakingTask.recentLimit))
            let chosen = try await pick.execute(level: .level3, recent: recent)
            XCTAssertFalse(recent.contains(chosen.id))
            history.append(chosen.id)
        }
    }

    // MARK: Offline checks

    func testOfflineChecksNeverRateOrEstimateALevel() async throws {
        let feedback = try await MockAssistantProvider().reviewSpeaking(SpeakingReviewRequest(
            task: task("s.3.001"), transcript: "저는 주말에 집에서 쉽니다 평일에 일이 많기 때문에 피곤합니다",
            speakingSeconds: 20, transcriptEdited: false, language: .english
        ))
        XCTAssertNil(feedback.verdict)
        XCTAssertTrue(feedback.criteria.isEmpty)
        XCTAssertTrue(feedback.corrections.isEmpty)
        XCTAssertNil(feedback.improvedAnswer)
        XCTAssertEqual(feedback.checks.map(\.name), ["Time used", "Pace", "Hint words", "Target grammar"])
        XCTAssertEqual(feedback.checks.map(\.passed), [true, nil, true, true], "2 of 3 hints, 20 of 30 seconds, 26 syllables")
        XCTAssertTrue(feedback.checks[1].comment.contains("78 syllables per minute"), feedback.checks[1].comment)
        XCTAssertTrue(feedback.checks[2].comment.contains("Not heard: 스트레스"), feedback.checks[2].comment)
        XCTAssertTrue(feedback.summary.contains("3 of 3"), "pace is information, not a pass or fail")
        XCTAssertTrue(feedback.summary.contains("Pronunciation is not graded"))
    }

    func testOfflineChecksFailAShortAnswerWithoutHintsOrGrammar() async throws {
        let feedback = try await MockAssistantProvider().reviewSpeaking(SpeakingReviewRequest(
            task: task("s.3.001", answerSeconds: 60), transcript: "저는 영화를 봅니다", speakingSeconds: 8, transcriptEdited: true, language: .khmer
        ))
        XCTAssertEqual(feedback.checks.map(\.passed), [false, nil, false, false])
        XCTAssertEqual(feedback.language, .khmer)
        XCTAssertFalse(feedback.checks[0].comment.contains("You spoke"), "comments follow the gloss language")
    }

    func testOfflineChecksLeaveOutPaceWhenNoTimeWasRecorded() async throws {
        let feedback = try await MockAssistantProvider().reviewSpeaking(SpeakingReviewRequest(
            task: task("s.3.001"), transcript: "", speakingSeconds: 0, transcriptEdited: false, language: .english
        ))
        XCTAssertEqual(feedback.checks.map(\.name), ["Time used", "Hint words", "Target grammar"])
        XCTAssertEqual(feedback.checks.map(\.passed), [false, false, false])
    }

    // MARK: Unclear parts

    func testOnlyLowConfidencePartsAreUnclear() {
        // Values measured on an iPhone 13 (ko-KR, on-device).
        let segments = [
            RecognisedSegment(text: "저는", confidence: 0.217), RecognisedSegment(text: "주말 레버 천지", confidence: 0.010),
            RecognisedSegment(text: "100 이사입니다.", confidence: 0.200), RecognisedSegment(text: "가끔", confidence: 0.532),
            RecognisedSegment(text: "친구로", confidence: 0.625), RecognisedSegment(text: "저는", confidence: 0.1),
            RecognisedSegment(text: "봅니다", confidence: 0.3), RecognisedSegment(text: " . ", confidence: 0.05),
        ]
        XCTAssertEqual(SpeechClarity.unclearPhrases(in: segments), ["저는", "주말 레버 천지", "100 이사입니다"],
                       "below the threshold only, in order, once each, without edge punctuation")
    }

    func testNoConfidenceDataMarksNothing() {
        XCTAssertNil(SpeechClarity.unclearPhrases(in: []))
        XCTAssertNil(SpeechClarity.unclearPhrases(in: [RecognisedSegment(text: "저는", confidence: 0), RecognisedSegment(text: "갑니다", confidence: 0)]),
                     "a recogniser that reports no confidence did not measure clarity")
        XCTAssertEqual(SpeechClarity.unclearPhrases(in: [RecognisedSegment(text: "저는", confidence: 0), RecognisedSegment(text: "갑니다", confidence: 0.6)]), [],
                       "zero means not reported, not unclear")
    }

    func testUnclearPartsBecomeAnUngradedCheckAndFollowTheTranscript() async throws {
        let request = SpeakingReviewRequest(
            task: task("s.3.001"), transcript: "저는 주말 레버 천지 쉽니다", speakingSeconds: 20, transcriptEdited: false,
            language: .english, unclearPhrases: ["주말 레버 천지", "사라진 말"]
        )
        let feedback = try await MockAssistantProvider().reviewSpeaking(request)
        XCTAssertEqual(feedback.checks.map(\.name), ["Time used", "Pace", "Unclear parts", "Hint words", "Target grammar"])
        let check = try XCTUnwrap(feedback.checks.first { $0.name == "Unclear parts" })
        XCTAssertNil(check.passed, "information, never a pass or fail")
        XCTAssertTrue(check.comment.contains("“주말 레버 천지”"), check.comment)
        XCTAssertFalse(check.comment.contains("사라진 말"), "a part no longer in the transcript is dropped")
        XCTAssertTrue(check.comment.contains("can also miss"), check.comment)
        XCTAssertEqual(feedback.unclearPhrases, ["주말 레버 천지"])
        XCTAssertTrue(feedback.summary.contains("of 3 passed"), "does not change the pass count")

        let khmer = try await MockAssistantProvider().reviewSpeaking(SpeakingReviewRequest(
            task: task("s.3.001"), transcript: "저는 주말 레버 천지 쉽니다", speakingSeconds: 20, transcriptEdited: false, language: .khmer, unclearPhrases: ["주말 레버 천지"]
        ))
        XCTAssertFalse(try XCTUnwrap(khmer.checks.first { $0.name == "Unclear parts" }).comment.contains("The device"))
    }

    func testUnclearPartsSurviveACorrectionAndAReview() async throws {
        let repository = MemoryAttempts()
        let save = SaveSpeakingAttempt(attempts: repository, dates: FixedDateProvider(Date(timeIntervalSince1970: 50)))
        let saved = try await save.execute(
            task: task("s.3.001"), transcript: "저는 주말 레버 천지 100 이사입니다", transcriptEdited: false, speakingSeconds: 20,
            language: .english, unclearPhrases: ["주말 레버 천지", "100 이사입니다"]
        )
        XCTAssertEqual(saved.feedback?.unclearPhrases, ["주말 레버 천지", "100 이사입니다"])

        let reviewed = try await ReviewSpeaking(providers: FixedAssistantProviderSource(RatingProvider()), attempts: repository)
            .execute(attempt: saved, task: task("s.3.001"), language: .english)
        XCTAssertEqual(reviewed.feedback?.providerName, "Rating")
        XCTAssertEqual(reviewed.feedback?.unclearPhrases, ["주말 레버 천지", "100 이사입니다"], "kept when another provider writes the feedback")
        XCTAssertTrue(reviewed.feedback?.checks.contains { $0.name == "Unclear parts" } == true)

        let corrected = try await save.execute(
            task: task("s.3.001"), transcript: "저는 주말에 보통 집에서 100 이사입니다", transcriptEdited: true, speakingSeconds: 20,
            language: .english, revising: reviewed
        )
        XCTAssertEqual(corrected.id, saved.id)
        XCTAssertEqual(corrected.feedback?.unclearPhrases, ["100 이사입니다"], "the corrected part is no longer marked")

        let fixed = try await save.execute(task: task("s.3.001"), transcript: "저는 주말에 보통 집에서 쉽니다", transcriptEdited: true, speakingSeconds: 20, language: .english, revising: corrected)
        XCTAssertEqual(fixed.feedback?.unclearPhrases, [], "measured, and nothing unclear is left")
        XCTAssertFalse(fixed.feedback?.checks.contains { $0.name == "Unclear parts" } == true)
    }

    func testOlderSavedFeedbackWithoutUnclearPartsStillDecodes() throws {
        // What builds before this feature stored: the same JSON without the key.
        let plain = SpeakingFeedback(providerName: "Built-in", language: .english, checks: [], criteria: [], verdict: nil, corrections: [], improvedAnswer: nil, summary: "s")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(plain)) as? [String: Any])
        object.removeValue(forKey: "unclearPhrases")
        let decoded = try JSONDecoder().decode(SpeakingFeedback.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.unclearPhrases)
        let withParts = SpeakingFeedback(providerName: "b", language: .english, checks: [], criteria: [], verdict: nil, corrections: [], improvedAnswer: nil, summary: "s", unclearPhrases: ["가"])
        XCTAssertEqual(try JSONDecoder().decode(SpeakingFeedback.self, from: JSONEncoder().encode(withParts)), withParts)
    }

    // MARK: Practice score

    func testPracticeScoreAddsFourPartsOfTwentyFive() {
        // s.3.001: 30 s, three hints (two used below), grammar 기 때문에.
        let answer = "저는 주말에 집에서 쉽니다 평일에 일이 많기 때문에 피곤합니다"
        let full = SpeakingPracticeScore(task: task("s.3.001"), transcript: answer, speakingSeconds: 20, unclearPhrases: [])
        XCTAssertEqual(full.parts.map(\.kind), [.time, .hintWords, .targetGrammar, .clarity])
        XCTAssertEqual(full.parts.map(\.points), [25, 17, 25, 25], "2 of 3 hints")
        XCTAssertEqual(full.total, 92)

        let weak = SpeakingPracticeScore(task: task("s.3.001", answerSeconds: 60), transcript: "저는 영화를 봅니다", speakingSeconds: 15, unclearPhrases: ["영화를"])
        XCTAssertEqual(weak.parts.map(\.points), [13, 0, 0, 16], "half of the needed time; 3 of 8 syllables unclear")
        XCTAssertEqual(weak.total, 29)
    }

    func testPracticeScoreLeavesOutClarityWhenItWasNotMeasured() {
        let answer = "저는 주말에 집에서 쉽니다 평일에 일이 많기 때문에 피곤합니다"
        let score = SpeakingPracticeScore(task: task("s.3.001"), transcript: answer, speakingSeconds: 20, unclearPhrases: nil)
        XCTAssertEqual(score.parts.map(\.points), [25, 17, 25, nil])
        XCTAssertEqual(score.total, 89, "67 of 75, so an unmeasured part neither helps nor hurts")
    }

    func testPracticeScoreIsZeroWithoutKoreanAndNeverLeavesItsRange() {
        XCTAssertEqual(SpeakingPracticeScore(task: task("s.3.001"), transcript: "hello", speakingSeconds: 30, unclearPhrases: []).total, 0)
        XCTAssertEqual(SpeakingPracticeScore(task: task("s.3.001"), transcript: "", speakingSeconds: 30, unclearPhrases: nil).total, 0)
        let long = SpeakingPracticeScore(task: task("s.3.001"), transcript: "저는 쉽니다", speakingSeconds: 900, unclearPhrases: ["저는", "쉽니다", "없는 말"])
        XCTAssertEqual(long.parts.map(\.points), [25, 8, 0, 0], "time is capped; one hint (쉬 in 쉽니다); every syllable unclear; a phrase not in the text is ignored")
        XCTAssertTrue((0...100).contains(long.total))
    }

    func testPracticeScoreComesFromTheSavedAttempt() async throws {
        let save = SaveSpeakingAttempt(attempts: MemoryAttempts(), dates: FixedDateProvider(Date(timeIntervalSince1970: 50)))
        let saved = try await save.execute(
            task: task("s.3.001"), transcript: "저는 주말에 집에서 쉽니다 평일에 일이 많기 때문에 피곤합니다", transcriptEdited: false,
            speakingSeconds: 20, language: .english, unclearPhrases: ["피곤합니다"]
        )
        XCTAssertEqual(SpeakingPracticeScore(task: task("s.3.001"), attempt: saved).parts.map(\.points), [25, 17, 25, 20], "5 of 26 syllables unclear")
        let unmeasured = try await save.execute(task: task("s.3.001"), transcript: "저는 쉽니다", transcriptEdited: false, speakingSeconds: 20, language: .english)
        XCTAssertNil(SpeakingPracticeScore(task: task("s.3.001"), attempt: unmeasured).parts.last?.points)
    }

    func testAProviderWithoutSpeakingSupportSaysSo() async throws {
        do {
            _ = try await SilentProvider().reviewSpeaking(SpeakingReviewRequest(task: task("s.3.001"), transcript: "가", speakingSeconds: 1, transcriptEdited: false, language: .english))
            XCTFail("reviewed without support")
        } catch let error as AssistantError {
            guard case .unavailable = error else { return XCTFail("\(error)") }
        }
    }

    // MARK: Comparing with a rewrite

    func testChangedSentencesArePairedInOrderWithoutReasons() {
        let original = "저는 작년에 부산에 갔습니다. 친구가 같이 갔어요. 바다가 예쁘어서 사진을 찍었습니다"
        let rewritten = "저는 작년에 부산에 갔습니다. 친구와 같이 갔어요. 바다가 예뻐서 사진을 찍었습니다."
        let changes = SpeakingRewrite.changes(from: original, to: rewritten)
        XCTAssertEqual(changes?.map(\.original), ["친구가 같이 갔어요", "바다가 예쁘어서 사진을 찍었습니다"])
        XCTAssertEqual(changes?.map(\.suggestion), ["친구와 같이 갔어요", "바다가 예뻐서 사진을 찍었습니다"])
        XCTAssertEqual(changes?.map(\.reason), ["", ""], "reasons are never invented")
        XCTAssertFalse(SpeakingRewrite.isUnchanged(original, rewritten))
    }

    func testSpacingPunctuationAndNormalisationAreNotChanges() {
        let original = "저는 주말에 쉽니다 그리고 영화를 봅니다"
        XCTAssertTrue(SpeakingRewrite.isUnchanged("저는 주말에 쉽니다. 영화를 봅니다.", "저는  주말에 쉽니다.\n영화를 봅니다"))
        XCTAssertEqual(SpeakingRewrite.changes(from: "저는 주말에, 쉽니다.", to: "저는 주말에 쉽니다."), [])
        XCTAssertTrue(SpeakingRewrite.isUnchanged(original, original.decomposedStringWithCanonicalMapping))
    }

    func testADifferentNumberOfSentencesCannotBePaired() {
        XCTAssertNil(SpeakingRewrite.changes(from: "영화를 봤어요 어제 재미있었어요", to: "어제 영화를 봤어요. 재미있었어요."))
        XCTAssertFalse(SpeakingRewrite.isUnchanged("영화를 봤어요 어제 재미있었어요", "어제 영화를 봤어요. 재미있었어요."))
    }

    // MARK: Saving and reviewing

    func testSaveRejectsBlankAndStoresTrimmedTranscriptWithOfflineChecks() async throws {
        let repository = MemoryAttempts()
        let save = SaveSpeakingAttempt(attempts: repository, dates: FixedDateProvider(Date(timeIntervalSince1970: 50)))
        do {
            _ = try await save.execute(task: task("s.3.001"), transcript: "  \n ", transcriptEdited: false, speakingSeconds: 5, language: .english)
            XCTFail("blank transcript saved")
        } catch let error as DomainError {
            XCTAssertEqual(error, .emptyAnswer)
        }
        let saved = try await save.execute(task: task("s.3.001"), transcript: "  저는 주말에 쉽니다 \n", transcriptEdited: true, speakingSeconds: -3, language: .english)
        XCTAssertEqual(saved.transcript, "저는 주말에 쉽니다")
        XCTAssertTrue(saved.transcriptEdited)
        XCTAssertEqual(saved.speakingSeconds, 0, "a negative duration is stored as zero")
        XCTAssertEqual(saved.createdAt, Date(timeIntervalSince1970: 50))
        XCTAssertEqual(saved.feedback?.checks.map(\.name), ["Time used", "Hint words", "Target grammar"])
        XCTAssertNil(saved.feedback?.verdict)
        let stored = try await repository.allAttempts()
        XCTAssertEqual(stored, [saved])
    }

    func testReviewStoresFeedbackAndKeepsTheOfflineChecks() async throws {
        let repository = MemoryAttempts()
        let attempt = SpeakingAttempt(taskID: SpeakingTaskID("s.3.001"), transcript: "저는 주말에 쉽니다", transcriptEdited: true, speakingSeconds: 20, createdAt: .now)
        try await repository.save(attempt)
        let provider = RatingProvider()
        let reviewed = try await ReviewSpeaking(providers: FixedAssistantProviderSource(provider), attempts: repository)
            .execute(attempt: attempt, task: task("s.3.001"), language: .khmer)
        XCTAssertEqual(reviewed.feedback?.verdict, .atTarget)
        XCTAssertEqual(reviewed.feedback?.providerName, "Rating")
        XCTAssertEqual(reviewed.feedback?.checks.map(\.name), ["Time used", "Pace", "Hint words", "Target grammar"], "filled in when the provider sends none")
        let stored = try await repository.allAttempts()
        XCTAssertEqual(stored.first?.feedback, reviewed.feedback)
        let request = await provider.lastRequest
        XCTAssertEqual(request?.transcript, "저는 주말에 쉽니다")
        XCTAssertEqual(request?.transcriptEdited, true)
        XCTAssertEqual(request?.speakingSeconds, 20)
        XCTAssertEqual(request?.language, .khmer)
    }

    func testReviewSurfacesADisabledAssistantAndStoresNothing() async throws {
        let repository = MemoryAttempts()
        let attempt = SpeakingAttempt(taskID: SpeakingTaskID("s.3.001"), transcript: "답", speakingSeconds: 5, createdAt: .now)
        do {
            _ = try await ReviewSpeaking(providers: DisabledAssistantProviderSource(), attempts: repository).execute(attempt: attempt, task: task("s.3.001"), language: .english)
            XCTFail("reviewed with the assistant off")
        } catch let error as AssistantError {
            guard case .disabled = error else { return XCTFail("\(error)") }
        }
        let stored = try await repository.allAttempts()
        XCTAssertTrue(stored.isEmpty)
    }

    func testFeedbackSurvivesJSONRoundTrip() throws {
        let feedback = SpeakingFeedback(
            providerName: "c", language: .khmer, checks: [.init(name: "Pace", passed: nil, comment: "x")],
            criteria: [.init(name: "Language use", rating: .meets, comment: "y")], verdict: .atTarget,
            corrections: [.init(original: "가요", suggestion: "갑니다", reason: "z")], improvedAnswer: "답", summary: "s"
        )
        let decoded = try JSONDecoder().decode(SpeakingFeedback.self, from: JSONEncoder().encode(feedback))
        XCTAssertEqual(decoded, feedback)
    }
}

private struct StaticTasks: SpeakingTaskRepository {
    let tasks: [SpeakingTask]
    func tasks() async throws -> [SpeakingTask] { tasks }
}

private struct SilentProvider: AssistantProvider {
    let name = "Silent"
    func explain(_ request: ExplanationRequest) async throws -> AssistantExplanation { throw AssistantError.disabled }
    func generate(_ request: PracticeRequest) async throws -> [DraftQuestion] { [] }
}

private actor MemoryAttempts: SpeakingAttemptRepository {
    private var stored: [UUID: SpeakingAttempt] = [:]
    func save(_ attempt: SpeakingAttempt) async throws { stored[attempt.id] = attempt }
    func attempts(for taskID: SpeakingTaskID) async throws -> [SpeakingAttempt] { stored.values.filter { $0.taskID == taskID } }
    func allAttempts() async throws -> [SpeakingAttempt] { Array(stored.values) }
}

/// Stands in for a network provider: ratings and a verdict, no offline checks.
private actor RatingProvider: AssistantProvider {
    nonisolated let name = "Rating"
    private(set) var lastRequest: SpeakingReviewRequest?
    func explain(_ request: ExplanationRequest) async throws -> AssistantExplanation { throw AssistantError.disabled }
    func generate(_ request: PracticeRequest) async throws -> [DraftQuestion] { [] }
    func reviewSpeaking(_ request: SpeakingReviewRequest) async throws -> SpeakingFeedback {
        lastRequest = request
        return SpeakingFeedback(
            providerName: name, language: request.language, checks: [],
            criteria: [.init(name: "Language use", rating: .meets, comment: "c")], verdict: .atTarget,
            corrections: [], improvedAnswer: "개선", summary: "s"
        )
    }
}
