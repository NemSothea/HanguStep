import DesignSystem
import Domain
@testable import Features
import Persistence
import XCTest

@MainActor
final class SpeakingViewModelTests: XCTestCase {
    private static func task(_ id: String, level: TOPIKLevel = .level3) -> SpeakingTask {
        SpeakingTask(
            id: SpeakingTaskID(id), type: .answerQuestion, level: level, prompt: "주말에 무엇을 합니까?",
            translation: Gloss(english: "q", khmer: "ស"), material: nil, prepSeconds: 3, answerSeconds: 4,
            hints: [
                SpeakingHint(korean: "주말", match: ["주말"], meaning: Gloss(english: "weekend", khmer: "ច")),
                SpeakingHint(korean: "쉬다", match: ["쉬"], meaning: Gloss(english: "to rest", khmer: "ស")),
            ],
            grammar: SpeakingGrammarTarget(id: nil, pattern: "-기 때문에", match: ["기때문에"]),
            modelAnswer: "모범", tips: Gloss(english: "t", khmer: "ត")
        )
    }

    private let capture = FakeCapture()
    private let attempts = InMemorySpeakingAttemptRepository()

    private func dependencies(tasks: [SpeakingTask], provider: any AssistantProvider = MockAssistantProvider(), reviewer: (any ReviewSpeakingUseCase)? = nil) -> AppDependencies {
        let questions = InMemoryQuestionRepository(questions: SampleContent.questions)
        let vocabulary = InMemoryVocabularyRepository(items: SampleContent.vocabulary)
        let grammar = InMemoryGrammarRepository(patterns: SampleContent.grammar)
        let learnerAttempts = InMemoryAttemptRepository()
        let sessions = InMemoryStudySessionRepository()
        let bookmarks = InMemoryBookmarkRepository()
        let notes = InMemoryLearnerNoteRepository()
        let settings = InMemoryLearnerSettingsRepository()
        let schedules = InMemoryReviewScheduleRepository()
        let repository = StaticTasks(tasks: tasks)
        return AppDependencies(
            loadDashboardSummary: LoadDashboardSummary(vocabulary: vocabulary, grammar: grammar, attempts: learnerAttempts, sessions: sessions, schedules: schedules, settings: settings),
            loadProgressReport: LoadProgressReport(attempts: learnerAttempts, sessions: sessions, schedules: schedules, settings: settings, vocabulary: vocabulary, grammar: grammar),
            listReviewQueue: ListReviewQueue(schedules: schedules, settings: settings, vocabulary: vocabulary, grammar: grammar),
            browseVocabulary: BrowseVocabulary(vocabulary: vocabulary),
            getVocabularyDetail: GetVocabularyDetail(vocabulary: vocabulary, bookmarks: bookmarks, notes: notes),
            browseGrammar: BrowseGrammar(grammar: grammar),
            getGrammarDetail: GetGrammarDetail(grammar: grammar, questions: questions, bookmarks: bookmarks, notes: notes),
            toggleBookmark: ToggleBookmark(bookmarks: bookmarks),
            listBookmarks: ListBookmarks(bookmarks: bookmarks, vocabulary: vocabulary, grammar: grammar),
            saveNote: SaveNote(notes: notes),
            startQuiz: StartQuizSession(questions: questions, sessions: sessions, attempts: learnerAttempts, schedules: schedules, settings: settings, shuffler: IdentityShuffler(), deviceName: "test"),
            resumeQuiz: ResumeQuizSession(questions: questions, sessions: sessions, attempts: learnerAttempts),
            submitAnswer: SubmitAnswer(sessions: sessions, attempts: learnerAttempts, schedules: schedules),
            finishQuiz: FinishQuizSession(sessions: sessions, attempts: learnerAttempts, questions: questions),
            listMistakes: ListMistakes(attempts: learnerAttempts, vocabulary: vocabulary, grammar: grammar),
            listHistory: ListQuizHistory(sessions: sessions, attempts: learnerAttempts),
            loadSettings: LoadSettings(repository: settings),
            saveSettings: SaveSettings(repository: settings),
            pronouncer: SilentPronouncer(),
            speakingTasks: repository,
            pickSpeakingTask: PickSpeakingTask(tasks: repository, shuffler: IdentityShuffler()),
            saveSpeakingAttempt: SaveSpeakingAttempt(attempts: attempts, dates: SystemDateProvider()),
            reviewSpeaking: reviewer ?? ReviewSpeaking(providers: FixedAssistantProviderSource(provider), attempts: attempts),
            speakingAttempts: attempts,
            speechRecorder: capture,
            speechTranscriber: capture
        )
    }

    /// A tick that returns at once: countdowns run to the end without waiting.
    private static let instant: @Sendable () async -> Void = { await Task.yield() }
    /// A tick that only returns when its task is cancelled: countdowns stay where they are.
    private static let frozen: @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(3600)) }

    private func model(tasks: [SpeakingTask]? = nil, level: TOPIKLevel = .level3, fixed: SpeakingTask? = nil, tick: @escaping @Sendable () async -> Void = SpeakingViewModelTests.instant, reviewer: (any ReviewSpeakingUseCase)? = nil) -> SpeakingPracticeViewModel {
        let pool = tasks ?? [Self.task("s.3.001"), Self.task("s.3.002"), Self.task("s.4.001", level: .level4)]
        return SpeakingPracticeViewModel(level: level, task: fixed, dependencies: dependencies(tasks: pool, reviewer: reviewer), tick: tick)
    }

    // MARK: Flow

    func testPrepareRecordTranscribeAndCheckRunsToTheEnd() async throws {
        let viewModel = model()
        await viewModel.load()
        XCTAssertEqual(viewModel.task?.id.rawValue, "s.3.001")
        XCTAssertEqual(viewModel.phase, .ready)
        XCTAssertFalse(viewModel.canShowModelAnswer, "hidden before the first try")

        viewModel.startPreparing()
        XCTAssertEqual(viewModel.phase, .preparing(remaining: 3))
        await viewModel.settle()

        XCTAssertEqual(viewModel.phase, .finished, "prep ran out, recording started and stopped at the answer time by itself")
        let events = await capture.events
        XCTAssertEqual(events, ["mic?", "speech?", "start s.3.001 max 4", "stop", "transcribe"])
        XCTAssertEqual(viewModel.current?.transcript, "저는 주말에 집에서 쉽니다")
        XCTAssertEqual(viewModel.current?.speakingSeconds, 3.5)
        XCTAssertEqual(viewModel.current?.transcriptEdited, false)
        XCTAssertEqual(viewModel.current?.feedback?.checks.map(\.name), ["Time used", "Pace", "Hint words", "Target grammar"])
        XCTAssertNil(viewModel.current?.feedback?.verdict)
        XCTAssertTrue(viewModel.canShowModelAnswer)
        XCTAssertTrue(viewModel.hasRecording)
        let stored = try await attempts.allAttempts()
        XCTAssertEqual(stored.map(\.id), [viewModel.current?.id])
    }

    func testRecordNowSkipsPreparationAndStopEndsEarly() async throws {
        let viewModel = model(tick: Self.frozen)
        await viewModel.load()
        viewModel.startPreparing()
        await viewModel.startRecording()
        XCTAssertEqual(viewModel.phase, .recording(remaining: 4))
        await viewModel.stopRecording()
        XCTAssertEqual(viewModel.phase, .finished)
        XCTAssertNotNil(viewModel.current)
        await viewModel.stopRecording()
        let events = await capture.events
        XCTAssertEqual(events.filter { $0 == "stop" }.count, 1, "a second stop does nothing")
    }

    func testMicrophoneDeniedExplainsAndRecordsNothing() async throws {
        await capture.set(microphone: false)
        let viewModel = model()
        await viewModel.load()
        await viewModel.startRecording()
        XCTAssertTrue(viewModel.microphoneDenied)
        XCTAssertEqual(viewModel.phase, .ready)
        let events = await capture.events
        XCTAssertEqual(events, ["mic?"], "no recording and no recognition request")
    }

    func testWithoutOnDeviceRecognitionNoRecognitionRequestIsMade() async throws {
        for (availability, problem) in [(TranscriptionAvailability.unsupported, SpeakingPracticeViewModel.TranscriptProblem.recognitionUnsupported), (.denied, .recognitionDenied)] {
            await capture.reset()
            await capture.set(availability: availability)
            let viewModel = model(tick: Self.frozen)
            await viewModel.load()
            await viewModel.startRecording()
            await viewModel.stopRecording()
            XCTAssertEqual(viewModel.phase, .finished)
            XCTAssertEqual(viewModel.transcriptProblem, problem)
            XCTAssertNil(viewModel.current)
            XCTAssertTrue(viewModel.canShowModelAnswer, "the learner can still compare with the model answer")
            let events = await capture.events
            XCTAssertFalse(events.contains("transcribe"), "\(availability)")
            let stored = try await attempts.allAttempts()
            XCTAssertTrue(stored.isEmpty)
        }
    }

    func testTranscriptionFailureKeepsTheRecordingAndSaysWhy() async throws {
        await capture.set(transcript: nil)
        let viewModel = model(tick: Self.frozen)
        await viewModel.load()
        await viewModel.startRecording()
        await viewModel.stopRecording()
        XCTAssertEqual(viewModel.transcriptProblem, .failed(SpeechCaptureError.noSpeechRecognised.localizedDescription))
        XCTAssertTrue(viewModel.hasRecording)
        XCTAssertNil(viewModel.current)
    }

    func testAnEmptyRecordingReturnsToReadyWithAMessage() async throws {
        await capture.set(seconds: 0)
        let viewModel = model(tick: Self.frozen)
        await viewModel.load()
        await viewModel.startRecording()
        await viewModel.stopRecording()
        XCTAssertEqual(viewModel.phase, .ready)
        XCTAssertEqual(viewModel.errorMessage, SpeechCaptureError.nothingRecorded.localizedDescription)
    }

    func testLeavingDuringRecordingDiscardsItAndBackgroundingKeepsIt() async throws {
        let leaving = model(tick: Self.frozen)
        await leaving.load()
        await leaving.startRecording()
        await leaving.abandonCapture()
        XCTAssertEqual(leaving.phase, .ready)
        var events = await capture.events
        XCTAssertEqual(events.last, "cancel")

        await capture.reset()
        let backgrounded = model(tick: Self.frozen)
        await backgrounded.load()
        await backgrounded.startRecording()
        await backgrounded.interrupt()
        XCTAssertEqual(backgrounded.phase, .finished)
        XCTAssertNotNil(backgrounded.current)
        events = await capture.events
        XCTAssertTrue(events.contains("stop"))
    }

    // MARK: Topics

    func testAnotherTopicNeverRepeatsOneAlreadyShownAndRespectsTheLevel() async throws {
        let pool = (1...4).map { Self.task("s.3.00\($0)") } + [Self.task("s.4.001", level: .level4)]
        let viewModel = model(tasks: pool)
        await viewModel.load()
        var shown = [viewModel.task?.id.rawValue]
        for _ in 0..<3 {
            await viewModel.nextTopic()
            shown.append(viewModel.task?.id.rawValue)
        }
        XCTAssertEqual(shown, ["s.3.001", "s.3.002", "s.3.003", "s.3.004"])
        await viewModel.nextTopic()
        XCTAssertEqual(viewModel.task?.level, .level3, "falls back to a level 3 topic once all were shown")
    }

    func testNoMatchingTopicShowsEmpty() async throws {
        let viewModel = model(tasks: [Self.task("s.3.001")], level: .level4)
        await viewModel.load()
        XCTAssertEqual(viewModel.phase, .empty)
        XCTAssertNil(viewModel.task)
    }

    func testOpeningATopicFromHistoryShowsItsLatestAttempt() async throws {
        let task = Self.task("s.3.002")
        try await attempts.save(SpeakingAttempt(taskID: task.id, transcript: "예전 답", speakingSeconds: 9, createdAt: Date(timeIntervalSince1970: 10)))
        try await attempts.save(SpeakingAttempt(taskID: task.id, transcript: "최근 답", speakingSeconds: 12, createdAt: Date(timeIntervalSince1970: 20)))
        let viewModel = model(fixed: task)
        await viewModel.load()
        XCTAssertEqual(viewModel.phase, .finished)
        XCTAssertEqual(viewModel.current?.transcript, "최근 답")
        XCTAssertEqual(viewModel.attempts.count, 2)
        viewModel.select(viewModel.attempts[1])
        XCTAssertEqual(viewModel.current?.transcript, "예전 답")

        let home = SpeakingHomeViewModel(dependencies: dependencies(tasks: [task]))
        await home.load()
        XCTAssertEqual(home.history.map(\.attempt.transcript), ["최근 답", "예전 답"])
    }

    func testHomeOffersOnlyLevelsThatHaveTopics() async {
        let pool = [Self.task("s.5.001", level: .level5), Self.task("s.3.001"), Self.task("s.3.002")]
        let home = SpeakingHomeViewModel(dependencies: dependencies(tasks: pool))
        await home.load()
        XCTAssertEqual(home.levels, [.level3, .level5])
    }

    // MARK: Transcript and feedback

    func testCorrectingTheTranscriptUpdatesTheSameAttemptAndReruns() async throws {
        let viewModel = model(tick: Self.frozen)
        await viewModel.load()
        await viewModel.startRecording()
        await viewModel.stopRecording()
        let original = try XCTUnwrap(viewModel.current)
        XCTAssertEqual(original.feedback?.checks.last?.passed, false, "target grammar not heard")

        viewModel.beginEditing()
        XCTAssertEqual(viewModel.draft, original.transcript)
        viewModel.draft = "  "
        await viewModel.saveEdit()
        XCTAssertEqual(viewModel.errorMessage, "The transcript cannot be empty.")
        XCTAssertTrue(viewModel.isEditing)

        viewModel.draft = "저는 피곤하기 때문에 주말에 집에서 쉽니다"
        await viewModel.saveEdit()
        XCTAssertFalse(viewModel.isEditing)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(viewModel.current?.id, original.id)
        XCTAssertEqual(viewModel.current?.transcriptEdited, true)
        XCTAssertEqual(viewModel.current?.speakingSeconds, original.speakingSeconds)
        XCTAssertEqual(viewModel.current?.feedback?.checks.last?.passed, true)
        let stored = try await attempts.allAttempts()
        XCTAssertEqual(stored.map(\.transcript), ["저는 피곤하기 때문에 주말에 집에서 쉽니다"], "updated, not duplicated")
    }

    func testUnclearPartsFromTheRecogniserAreStoredWithTheAttempt() async throws {
        await capture.set(unclear: ["주말에"])
        let viewModel = model(tick: Self.frozen)
        await viewModel.load()
        await viewModel.startRecording()
        await viewModel.stopRecording()
        XCTAssertEqual(viewModel.current?.feedback?.unclearPhrases, ["주말에"])
        XCTAssertEqual(viewModel.current?.feedback?.checks.map(\.name), ["Time used", "Pace", "Unclear parts", "Hint words", "Target grammar"])
        let stored = try await attempts.allAttempts()
        XCTAssertEqual(stored.first?.feedback?.unclearPhrases, ["주말에"])
    }

    func testFeedbackIsStoredAndAFailureIsShownWithoutLosingTheChecks() async throws {
        let viewModel = model(tick: Self.frozen)
        viewModel.language = .khmer
        await viewModel.load()
        await viewModel.startRecording()
        await viewModel.stopRecording()
        await viewModel.requestFeedback()
        XCTAssertNil(viewModel.reviewError)
        XCTAssertEqual(viewModel.current?.feedback?.language, .khmer)
        XCTAssertEqual(viewModel.attempts.first?.feedback, viewModel.current?.feedback)

        let failing = model(tick: Self.frozen, reviewer: UnavailableAssistant())
        await failing.load()
        await failing.startRecording()
        await failing.stopRecording()
        await failing.requestFeedback()
        XCTAssertNotNil(failing.reviewError)
        XCTAssertFalse(failing.isReviewing)
        XCTAssertEqual(failing.current?.feedback?.checks.isEmpty, false)
    }
}

private struct StaticTasks: SpeakingTaskRepository {
    let tasks: [SpeakingTask]
    func tasks() async throws -> [SpeakingTask] { tasks }
}

/// Microphone and recogniser stand-in that logs every call.
private actor FakeCapture: SpeechRecorder, SpeechTranscriber {
    private(set) var events: [String] = []
    private var microphone = true
    private var availability = TranscriptionAvailability.available
    private var transcript: String? = "저는 주말에 집에서 쉽니다"
    private var seconds = 3.5
    private var active: SpeakingTaskID?
    private var kept: Set<SpeakingTaskID> = []

    func set(microphone: Bool) { self.microphone = microphone }
    func set(availability: TranscriptionAvailability) { self.availability = availability }
    func set(transcript: String?) { self.transcript = transcript }
    private var unclear: [String]?
    func set(unclear: [String]?) { self.unclear = unclear }
    func set(seconds: Double) { self.seconds = seconds }
    func reset() {
        events = []
        kept = []
        active = nil
    }

    func requestPermission() async -> Bool {
        events.append("mic?")
        return microphone
    }
    func start(taskID: SpeakingTaskID, maxSeconds: Int) async throws {
        events.append("start \(taskID.rawValue) max \(maxSeconds)")
        active = taskID
    }
    func stop() async throws -> SpeakingRecording {
        guard let taskID = active else { throw SpeechCaptureError.notRecording }
        events.append("stop")
        active = nil
        guard seconds > 0 else { throw SpeechCaptureError.nothingRecorded }
        kept.insert(taskID)
        return SpeakingRecording(url: URL(fileURLWithPath: "/tmp/\(taskID.rawValue).m4a"), seconds: seconds)
    }
    func cancel() async {
        events.append("cancel")
        active = nil
    }
    func recording(for taskID: SpeakingTaskID) async -> URL? {
        kept.contains(taskID) ? URL(fileURLWithPath: "/tmp/\(taskID.rawValue).m4a") : nil
    }
    func deleteAll() async throws -> Int {
        defer { kept = [] }
        return kept.count
    }
    func availability() async -> TranscriptionAvailability { availability }
    func requestPermission() async -> TranscriptionAvailability {
        events.append("speech?")
        return availability
    }
    func transcribe(_ recording: URL) async throws -> SpeechTranscript {
        events.append("transcribe")
        guard let transcript else { throw SpeechCaptureError.noSpeechRecognised }
        return SpeechTranscript(text: transcript, unclearPhrases: unclear)
    }
}
