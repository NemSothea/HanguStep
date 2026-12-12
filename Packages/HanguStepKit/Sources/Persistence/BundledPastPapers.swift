import Domain
import Foundation

/// The learner's private past-paper pack (ADR-017): `PastPapers/<paper>.json` plus
/// `PastPapers/audio/*.m4a` in the app bundle. The folder exists only in builds made
/// on the developer's Mac from the git-ignored `PrivatePack/`; elsewhere this is empty.
public struct BundledPastPapers: PastPaperRepository {
    public static let directory = "PastPapers"

    public enum Error: Swift.Error, Equatable, CustomStringConvertible {
        case malformed(file: String, detail: String)
        case invalid(paper: String, detail: String)

        public var description: String {
            switch self {
            case let .malformed(file, detail): return "\(file): \(detail)"
            case let .invalid(paper, detail): return "\(paper): \(detail)"
            }
        }
    }

    private let root: URL?

    /// The pack inside the app bundle, if it was copied in.
    public init(bundle: Bundle = .main) {
        root = bundle.resourceURL?.appendingPathComponent(Self.directory, isDirectory: true)
    }

    /// A pack directory on disk (tests and tools).
    public init(directory: URL) {
        root = directory
    }

    public func papers() async throws -> [PastPaper] {
        try load()
    }

    /// Decodes and validates every paper. Throws on the first problem.
    public func load() throws -> [PastPaper] {
        guard let root, let files = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        var papers: [PastPaper] = []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension == "json" {
            let paper: Paper
            do {
                paper = try JSONDecoder().decode(Paper.self, from: Data(contentsOf: file))
            } catch {
                throw Error.malformed(file: file.lastPathComponent, detail: String(describing: error))
            }
            papers.append(try paper.pastPaper(root: root))
        }
        return papers
    }

    private struct Paper: Decodable {
        let id: String
        let title: String
        let items: [Item]

        func pastPaper(root: URL) throws -> PastPaper {
            func fail(_ detail: String) -> Error { .invalid(paper: id, detail: detail) }
            guard !items.isEmpty else { throw fail("no items") }
            var numbers = Set<Int>()
            let converted = try items.map { item -> PastPaperItem in
                guard !item.questions.isEmpty else { throw fail("item \(item.id) has no questions") }
                guard !item.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw fail("item \(item.id) has no script") }
                let questions = try item.questions.map { q -> PastPaperQuestion in
                    guard numbers.insert(q.number).inserted else { throw fail("duplicate question \(q.number)") }
                    guard q.options.count == 4, q.options.allSatisfy({ !$0.isEmpty }) else { throw fail("question \(q.number) needs 4 options") }
                    guard (1...4).contains(q.answer) else { throw fail("question \(q.number) answer \(q.answer)") }
                    return PastPaperQuestion(number: q.number, instruction: q.instruction, options: q.options, answer: q.answer - 1)
                }
                let url = root.appendingPathComponent(item.audio)
                return PastPaperItem(
                    id: item.id,
                    audio: FileManager.default.fileExists(atPath: url.path) ? url : nil,
                    script: item.script,
                    questions: questions
                )
            }
            return PastPaper(id: id, title: title, items: converted)
        }
    }

    private struct Item: Decodable {
        let id: String
        /// Path relative to the pack directory.
        let audio: String
        let script: String
        let questions: [Question]
    }

    private struct Question: Decodable {
        let number: Int
        let instruction: String
        let options: [String]
        /// 1 to 4, as on the official answer key.
        let answer: Int
    }
}
