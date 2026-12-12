import Foundation

/// A past TOPIK listening paper from the learner's private pack (ADR-017).
public struct PastPaper: Identifiable, Hashable, Sendable {
    public let id: String
    /// Shown as is, for example "제83회 TOPIK II 듣기".
    public let title: String
    public let items: [PastPaperItem]

    public init(id: String, title: String, items: [PastPaperItem]) {
        self.id = id
        self.title = title
        self.items = items
    }

    public var questionCount: Int { items.reduce(0) { $0 + $1.questions.count } }
}

/// One recording and the questions asked about it: one question, or a pair such as 21-22.
public struct PastPaperItem: Identifiable, Hashable, Sendable {
    public let id: String
    /// The exam recording of this item, when the file is present.
    public let audio: URL?
    /// The official script, shown after answering.
    public let script: String
    public let questions: [PastPaperQuestion]

    public init(id: String, audio: URL?, script: String, questions: [PastPaperQuestion]) {
        self.id = id
        self.audio = audio
        self.script = script
        self.questions = questions
    }
}

public struct PastPaperQuestion: Hashable, Sendable {
    /// The question number on the paper.
    public let number: Int
    public let instruction: String
    public let options: [String]
    /// Index into `options` of the official answer.
    public let answer: Int

    public init(number: Int, instruction: String, options: [String], answer: Int) {
        self.number = number
        self.instruction = instruction
        self.options = options
        self.answer = answer
    }
}

public protocol PastPaperRepository: Sendable {
    func papers() async throws -> [PastPaper]
}

/// No private pack in this build: the feature stays hidden.
public struct NoPastPapers: PastPaperRepository {
    public init() {}
    public func papers() async throws -> [PastPaper] { [] }
}

/// One pass through a paper, question by question. Not recorded (ADR-017).
public struct PastPaperRun: Sendable {
    public struct Step: Hashable, Sendable {
        public let item: Int
        public let question: Int
    }

    public let paper: PastPaper
    public let steps: [Step]
    public private(set) var position = 0
    /// Chosen option per question number.
    public private(set) var choices: [Int: Int] = [:]

    public init(paper: PastPaper) {
        self.paper = paper
        steps = paper.items.indices.flatMap { item in
            paper.items[item].questions.indices.map { Step(item: item, question: $0) }
        }
    }

    public var isFinished: Bool { position >= steps.count }
    public var item: PastPaperItem? { isFinished ? nil : paper.items[steps[position].item] }
    public var question: PastPaperQuestion? {
        guard let item, !isFinished else { return nil }
        return item.questions[steps[position].question]
    }

    /// True when the current question starts a new recording, so it should play.
    public var startsItem: Bool { !isFinished && steps[position].question == 0 }

    /// The option chosen for the current question, once answered.
    public var currentChoice: Int? { question.flatMap { choices[$0.number] } }

    /// Records the first choice for the current question. Returns whether it was right.
    @discardableResult
    public mutating func choose(_ option: Int) -> Bool {
        guard let question else { return false }
        if choices[question.number] == nil, question.options.indices.contains(option) {
            choices[question.number] = option
        }
        return choices[question.number] == question.answer
    }

    public mutating func advance() {
        if !isFinished { position += 1 }
    }

    public var answeredCount: Int { choices.count }

    public var correctCount: Int {
        allQuestions.filter { choices[$0.number] == $0.answer }.count
    }

    /// Answered wrongly, in paper order.
    public var missed: [PastPaperQuestion] {
        allQuestions.filter { question in
            choices[question.number].map { $0 != question.answer } ?? false
        }
    }

    private var allQuestions: [PastPaperQuestion] { paper.items.flatMap(\.questions) }
}
