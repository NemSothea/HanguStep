import DesignSystem
import Domain
import Foundation

/// The papers in the learner's private pack (ADR-017). Empty without a pack.
@MainActor
@Observable
public final class PastPaperListViewModel {
    public private(set) var papers: [PastPaper] = []
    public private(set) var errorMessage: String?
    private let repository: any PastPaperRepository

    public init(repository: any PastPaperRepository) { self.repository = repository }

    public func load() async {
        do { papers = try await repository.papers() } catch { errorMessage = String(describing: error) }
    }
}

/// One pass through a paper: play the exam recording, choose, check, next.
@MainActor
@Observable
public final class PastPaperSessionViewModel {
    public private(set) var run: PastPaperRun
    private let pronouncer: any Pronouncer

    public init(paper: PastPaper, pronouncer: any Pronouncer) {
        run = PastPaperRun(paper: paper)
        self.pronouncer = pronouncer
    }

    public var item: PastPaperItem? { run.item }
    public var question: PastPaperQuestion? { run.question }
    public var isAnswered: Bool { run.currentChoice != nil }
    public var isFinished: Bool { run.isFinished }
    public var progressText: String { "\(min(run.position + 1, run.steps.count)) of \(run.steps.count)" }
    public var progress: Double { run.steps.isEmpty ? 0 : Double(run.position) / Double(run.steps.count) }
    /// True when the current question shares its recording with the previous one.
    public var isSecondOfPair: Bool { !run.isFinished && !run.startsItem }

    public func start() {
        if run.startsItem { play() }
    }

    public func play() {
        guard let url = run.item?.audio else { return }
        let pronouncer = pronouncer
        Task { await pronouncer.play(url) }
    }

    public func choose(_ option: Int) {
        guard !isAnswered else { return }
        run.choose(option)
    }

    public func optionState(_ index: Int) -> OptionState {
        guard let question, let choice = run.currentChoice else { return .idle }
        if index == question.answer { return .correct }
        if index == choice { return .incorrect }
        return .dimmed
    }

    public var isCorrect: Bool {
        guard let question, let choice = run.currentChoice else { return false }
        return choice == question.answer
    }

    public func next() {
        let wasLastOfItem = run.position + 1 >= run.steps.count || run.steps[run.position + 1].item != run.steps[run.position].item
        if wasLastOfItem { stop() }
        run.advance()
        if run.startsItem { play() }
    }

    public func stop() {
        let pronouncer = pronouncer
        Task { await pronouncer.stop() }
    }
}
