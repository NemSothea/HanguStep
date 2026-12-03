import Domain
import Foundation

/// Speaking prompts shipped in `Content/speaking/*.json` (ADR-014).
/// Read-only and small, so they are decoded on demand rather than imported into Core Data.
public struct BundledSpeakingTasks: SpeakingTaskRepository {
    public enum Error: Swift.Error, Equatable, CustomStringConvertible {
        case malformed(file: String, detail: String)
        case invalid(id: String, detail: String)

        public var description: String {
            switch self {
            case let .malformed(file, detail): return "\(file): \(detail)"
            case let .invalid(id, detail): return "\(id): \(detail)"
            }
        }
    }

    private let directory: URL?

    /// The prompts shipped with the app.
    public init() {
        directory = Bundle.module.url(forResource: BundledContent.directory, withExtension: nil)?.appendingPathComponent("speaking", isDirectory: true)
    }

    /// Prompts under `<root>/speaking`, for `content-lint` on the source tree.
    public init(contentDirectory root: URL) {
        directory = root.appendingPathComponent("speaking", isDirectory: true)
    }

    public func tasks() async throws -> [SpeakingTask] {
        try load()
    }

    /// Decodes and validates every file. Throws on the first problem.
    public func load() throws -> [SpeakingTask] {
        guard let directory, let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        var tasks: [SpeakingTask] = []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension == "json" {
            let part: Part
            do {
                part = try JSONDecoder().decode(Part.self, from: Data(contentsOf: file))
            } catch {
                throw Error.malformed(file: "speaking/\(file.lastPathComponent)", detail: String(describing: error))
            }
            tasks += try part.tasks.map { try $0.task() }
        }
        var seen = Set<SpeakingTaskID>()
        for task in tasks where !seen.insert(task.id).inserted {
            throw Error.invalid(id: task.id.rawValue, detail: "duplicate id")
        }
        return tasks
    }

    private struct Part: Decodable {
        let tasks: [Item]
    }

    private struct Hint: Decodable {
        let ko: String
        let match: [String]
        let en: String
        let km: String
    }

    private struct Grammar: Decodable {
        let id: String?
        let pattern: String
        let match: [String]
    }

    private struct Item: Decodable {
        let id: String
        let type: SpeakingTaskType
        let level: Int
        let prompt: String
        let translation: ContentFile.Text
        let material: String?
        let prepSeconds: Int
        let answerSeconds: Int
        let hints: [Hint]
        let grammar: Grammar
        let modelAnswer: String
        let tips: ContentFile.Text

        func task() throws -> SpeakingTask {
            func fail(_ detail: String) -> Error { .invalid(id: id, detail: detail) }
            func blank(_ value: String) -> Bool { value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard let topik = TOPIKLevel(rawValue: level) else { throw fail("level \(level)") }
            let required = [
                ("prompt", prompt), ("translation.en", translation.en), ("translation.km", translation.km),
                ("modelAnswer", modelAnswer), ("tips.en", tips.en), ("grammar.pattern", grammar.pattern),
            ]
            for (name, value) in required where blank(value) { throw fail("empty \(name)") }
            guard prepSeconds > 0, answerSeconds > 0 else { throw fail("prepSeconds and answerSeconds must be above zero") }
            if type == .completeConversation, blank(material ?? "") { throw fail("completeConversation needs material") }
            guard (2...3).contains(hints.count) else { throw fail("\(hints.count) hints, expected 2 or 3") }
            for hint in hints {
                for (name, value) in [("ko", hint.ko), ("en", hint.en), ("km", hint.km)] where blank(value) { throw fail("hint with empty \(name)") }
                guard SpeakingText.contains(modelAnswer, anyOf: hint.match) else { throw fail("hint \(hint.ko) does not occur in the model answer") }
            }
            guard SpeakingText.contains(modelAnswer, anyOf: grammar.match) else { throw fail("grammar \(grammar.pattern) does not occur in the model answer") }
            return SpeakingTask(
                id: SpeakingTaskID(id), type: type, level: topik, prompt: prompt,
                translation: Gloss(english: translation.en, khmer: translation.km),
                material: material.flatMap { blank($0) ? nil : $0 },
                prepSeconds: prepSeconds, answerSeconds: answerSeconds,
                hints: hints.map { SpeakingHint(korean: $0.ko, match: $0.match, meaning: Gloss(english: $0.en, khmer: $0.km)) },
                grammar: SpeakingGrammarTarget(id: grammar.id.map { GrammarID($0) }, pattern: grammar.pattern, match: grammar.match),
                modelAnswer: modelAnswer, tips: Gloss(english: tips.en, khmer: tips.km)
            )
        }
    }
}
