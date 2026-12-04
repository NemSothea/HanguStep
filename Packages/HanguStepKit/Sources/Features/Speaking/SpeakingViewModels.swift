import DesignSystem
import Domain
import Foundation
import Observation

/// One past answer with its topic, for the history list.
public struct SpeakingHistoryItem: Identifiable, Hashable, Sendable {
    public let attempt: SpeakingAttempt
    public let task: SpeakingTask
    public var id: UUID { attempt.id }
    public var score: SpeakingPracticeScore { SpeakingPracticeScore(task: task, attempt: attempt) }
}

@MainActor
@Observable
public final class SpeakingHomeViewModel {
    public private(set) var history: [SpeakingHistoryItem] = []
    /// Levels that have at least one topic, lowest first (ADR-015).
    public private(set) var levels: [TOPIKLevel] = []
    public private(set) var errorMessage: String?

    private let tasks: any SpeakingTaskRepository
    private let attempts: any SpeakingAttemptRepository

    public init(dependencies: AppDependencies) {
        tasks = dependencies.speakingTasks
        attempts = dependencies.speakingAttempts
    }

    /// The latest attempts whose topic still ships with the app.
    public func load() async {
        do {
            let all = try await tasks.tasks()
            levels = Set(all.map(\.level)).sorted()
            let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            history = try await attempts.allAttempts().prefix(20).compactMap { attempt in
                byID[attempt.taskID].map { SpeakingHistoryItem(attempt: attempt, task: $0) }
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Drives one speaking topic: prepare, record, transcribe, check, review (ADR-014).
/// It holds presentation state only; recording, recognition and storage sit behind protocols.
@MainActor
@Observable
public final class SpeakingPracticeViewModel {
    public enum Phase: Equatable {
        case loading
        /// No topic matches the chosen level and type.
        case empty
        case ready
        case preparing(remaining: Int)
        case recording(remaining: Int)
        case transcribing
        /// A recording exists; `current` holds the attempt when it could be transcribed.
        case finished
    }

    /// Why a finished recording has no transcript.
    public enum TranscriptProblem: Equatable {
        case recognitionDenied
        case recognitionUnsupported
        case failed(String)
    }

    public let level: TOPIKLevel
    public let type: SpeakingTaskType?
    public private(set) var task: SpeakingTask?
    public private(set) var phase: Phase = .loading
    public private(set) var attempts: [SpeakingAttempt] = []
    /// The attempt on screen: the one just recorded or one picked from history.
    public private(set) var current: SpeakingAttempt?
    public private(set) var transcriptProblem: TranscriptProblem?
    public private(set) var microphoneDenied = false
    public private(set) var errorMessage: String?
    public private(set) var hasRecording = false
    public private(set) var isReviewing = false
    public private(set) var reviewError: String?
    public private(set) var isEditing = false
    /// The transcript while the learner corrects it.
    public var draft = ""

    private let pick: any PickSpeakingTaskUseCase
    private let save: any SaveSpeakingAttemptUseCase
    private let reviewer: any ReviewSpeakingUseCase
    private let repository: any SpeakingAttemptRepository
    private let recorder: any SpeechRecorder
    private let transcriber: any SpeechTranscriber
    private let pronouncer: any Pronouncer
    private let tick: @Sendable () async -> Void

    private var timer: Task<Void, Never>?
    private var generation = 0
    /// Topics shown since this screen opened, so "Another topic" does not come back to one.
    private var seen: [SpeakingTaskID] = []

    /// - Parameters:
    ///   - task: a fixed topic (opened from history); nil picks one at random.
    ///   - tick: one second of waiting. Tests inject an immediate one.
    public init(
        level: TOPIKLevel, type: SpeakingTaskType? = nil, task: SpeakingTask? = nil, dependencies: AppDependencies,
        tick: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(1)) }
    ) {
        self.level = level
        self.type = type
        self.task = task
        pick = dependencies.pickSpeakingTask
        save = dependencies.saveSpeakingAttempt
        reviewer = dependencies.reviewSpeaking
        repository = dependencies.speakingAttempts
        recorder = dependencies.speechRecorder
        transcriber = dependencies.speechTranscriber
        pronouncer = dependencies.pronouncer
        self.tick = tick
    }

    /// The model answer stays hidden until the learner has tried once.
    public var canShowModelAnswer: Bool { hasRecording || !attempts.isEmpty }

    public var isBusy: Bool {
        switch phase {
        case .loading, .preparing, .recording, .transcribing: return true
        case .empty, .ready, .finished: return false
        }
    }

    // MARK: Topic

    public func load() async {
        guard phase == .loading else { return }
        if let task {
            await show(task, selectLatest: true)
        } else {
            await nextTopic()
        }
    }

    /// Picks another random topic, skipping recent ones and those already shown here.
    public func nextTopic() async {
        await abandonCapture()
        do {
            let recent = try await repository.recentTaskIDs()
            let next = try await pick.execute(level: level, type: type, recent: recent + seen)
            await show(next, selectLatest: false)
        } catch DomainError.emptyPool {
            task = nil
            phase = .empty
        } catch {
            errorMessage = error.localizedDescription
            phase = task == nil ? .empty : .ready
        }
    }

    private func show(_ task: SpeakingTask, selectLatest: Bool) async {
        self.task = task
        if !seen.contains(task.id) { seen.append(task.id) }
        current = nil
        transcriptProblem = nil
        microphoneDenied = false
        errorMessage = nil
        reviewError = nil
        isEditing = false
        attempts = (try? await repository.attempts(for: task.id)) ?? []
        hasRecording = await recorder.recording(for: task.id) != nil
        if selectLatest, let latest = attempts.first {
            current = latest
            phase = .finished
        } else {
            phase = .ready
        }
    }

    // MARK: Prepare and record

    public func startPreparing() {
        guard let task, phase == .ready || phase == .finished else { return }
        resetForNewRecording()
        phase = .preparing(remaining: task.prepSeconds)
        countdown(from: task.prepSeconds, phase: { .preparing(remaining: $0) }) { [weak self] in
            await self?.startRecording(fromTimer: true)
        }
    }

    /// Starts recording now, skipping whatever preparation time is left.
    public func startRecording() async {
        await startRecording(fromTimer: false)
    }

    private func startRecording(fromTimer: Bool) async {
        guard let task else { return }
        switch phase {
        case .ready, .finished, .preparing: break
        case .loading, .empty, .recording, .transcribing: return
        }
        if !fromTimer { cancelTimer() }
        resetForNewRecording()
        // Asked on the first Record, never at launch (ADR-014).
        guard await recorder.requestPermission() else {
            microphoneDenied = true
            phase = .ready
            return
        }
        // Recognition is optional: without it the learner still records and compares.
        _ = await transcriber.requestPermission()
        do {
            try await recorder.start(taskID: task.id, maxSeconds: task.answerSeconds)
        } catch {
            errorMessage = error.localizedDescription
            phase = .ready
            return
        }
        phase = .recording(remaining: task.answerSeconds)
        countdown(from: task.answerSeconds, phase: { .recording(remaining: $0) }) { [weak self] in
            await self?.stopRecording(fromTimer: true)
        }
    }

    /// Ends the recording early. The timer calls the same path when the answer time is up.
    public func stopRecording() async {
        await stopRecording(fromTimer: false)
    }

    private func stopRecording(fromTimer: Bool) async {
        guard let task, case .recording = phase else { return }
        if !fromTimer { cancelTimer() }
        phase = .transcribing
        let recording: SpeakingRecording
        do {
            recording = try await recorder.stop()
        } catch {
            errorMessage = error.localizedDescription
            phase = .ready
            return
        }
        hasRecording = true
        switch await transcriber.availability() {
        case .available: break
        case .denied, .notDetermined:
            transcriptProblem = .recognitionDenied
            phase = .finished
            return
        case .unsupported:
            transcriptProblem = .recognitionUnsupported
            phase = .finished
            return
        }
        do {
            let transcript = try await transcriber.transcribe(recording.url)
            let saved = try await save.execute(
                task: task, transcript: transcript.text, transcriptEdited: false, speakingSeconds: recording.seconds,
                language: language, unclearPhrases: transcript.unclearPhrases
            )
            attempts.insert(saved, at: 0)
            current = saved
        } catch {
            transcriptProblem = .failed(error.localizedDescription)
        }
        phase = .finished
    }

    /// Leaves the topic: stops timers and discards a recording in progress.
    public func abandonCapture() async {
        cancelTimer()
        await pronouncer.stop()
        switch phase {
        case .preparing, .recording:
            await recorder.cancel()
            phase = .ready
        case .loading, .empty, .ready, .transcribing, .finished:
            break
        }
    }

    /// The app went to the background: keep what was recorded so far.
    public func interrupt() async {
        switch phase {
        case .recording: await stopRecording()
        case .preparing: await abandonCapture()
        case .loading, .empty, .ready, .transcribing, .finished: break
        }
    }

    private func resetForNewRecording() {
        current = nil
        transcriptProblem = nil
        microphoneDenied = false
        errorMessage = nil
        reviewError = nil
        isEditing = false
    }

    // MARK: Transcript and feedback

    /// Comments follow the learner's gloss language; the view sets it before recording.
    public var language: GlossLanguage = .english

    public func beginEditing() {
        guard let current else { return }
        draft = current.transcript
        isEditing = true
    }

    public func cancelEditing() {
        isEditing = false
    }

    /// Stores the corrected transcript on the same attempt and reruns the offline checks.
    public func saveEdit() async {
        guard let task, let attempt = current else { return }
        let corrected = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard corrected != attempt.transcript else {
            isEditing = false
            return
        }
        do {
            let saved = try await save.execute(
                task: task, transcript: corrected, transcriptEdited: true, speakingSeconds: attempt.speakingSeconds,
                language: language, revising: attempt
            )
            replace(saved)
            isEditing = false
            errorMessage = nil
            reviewError = nil
        } catch DomainError.emptyAnswer {
            errorMessage = "The transcript cannot be empty."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The practice score of one of this topic's attempts.
    public func score(for attempt: SpeakingAttempt) -> SpeakingPracticeScore? {
        task.map { SpeakingPracticeScore(task: $0, attempt: attempt) }
    }

    /// Asks the configured assistant to review the current transcript.
    public func requestFeedback() async {
        guard let task, let attempt = current, !isReviewing else { return }
        isReviewing = true
        reviewError = nil
        defer { isReviewing = false }
        do {
            replace(try await reviewer.execute(attempt: attempt, task: task, language: language))
        } catch {
            reviewError = error.localizedDescription
        }
    }

    public func select(_ attempt: SpeakingAttempt) {
        guard !isBusy else { return }
        current = attempt
        transcriptProblem = nil
        reviewError = nil
        isEditing = false
        phase = .finished
    }

    public func playRecording() async {
        guard let task, let url = await recorder.recording(for: task.id) else { return }
        await pronouncer.play(url)
    }

    private func replace(_ attempt: SpeakingAttempt) {
        current = attempt
        if let index = attempts.firstIndex(where: { $0.id == attempt.id }) { attempts[index] = attempt }
    }

    // MARK: Timer

    private func countdown(from seconds: Int, phase make: @escaping (Int) -> Phase, finish: @escaping @MainActor () async -> Void) {
        timer?.cancel()
        generation += 1
        let mine = generation
        let tick = tick
        timer = Task { [weak self] in
            var remaining = seconds
            while remaining > 0 {
                await tick()
                guard !Task.isCancelled, let self, self.generation == mine else { return }
                remaining -= 1
                self.phase = make(remaining)
            }
            guard !Task.isCancelled else { return }
            await finish()
            if let self, self.generation == mine { self.timer = nil }
        }
    }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
        generation += 1
    }

    /// Waits until the running countdown and whatever it starts have finished. Tests only.
    func settle() async {
        var waited = -1
        while let running = timer, waited != generation {
            waited = generation
            await running.value
        }
    }
}
