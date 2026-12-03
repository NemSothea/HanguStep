@preconcurrency import CoreData
import Domain
import Foundation

/// Speaking attempts in the learner store (synced with CloudKit when enabled): the
/// transcript and its feedback, never audio (ADR-014). Feedback is kept as JSON: it is
/// shown, never queried.
public struct CoreDataSpeakingAttemptRepository: SpeakingAttemptRepository {
    private let context: NSManagedObjectContext

    public init(controller: PersistenceController) {
        context = controller.newBackgroundContext()
    }

    public func save(_ attempt: SpeakingAttempt) async throws {
        let feedbackJSON = try attempt.feedback.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        try await context.perform {
            let request = NSFetchRequest<CDSpeakingAttempt>(entityName: "CDSpeakingAttempt")
            request.predicate = NSPredicate(format: "id == %@", attempt.id.uuidString)
            request.fetchLimit = 1
            let row = try context.fetch(request).first ?? {
                let new = CDSpeakingAttempt(context: context)
                new.id = attempt.id.uuidString
                new.taskID = attempt.taskID.rawValue
                new.speakingSeconds = attempt.speakingSeconds
                new.createdAt = attempt.createdAt
                return new
            }()
            row.transcript = attempt.transcript
            row.transcriptEdited = attempt.transcriptEdited
            row.feedbackJSON = feedbackJSON
            try context.save()
        }
    }

    public func attempts(for taskID: SpeakingTaskID) async throws -> [SpeakingAttempt] {
        try await fetch(NSPredicate(format: "taskID == %@", taskID.rawValue))
    }

    public func allAttempts() async throws -> [SpeakingAttempt] {
        try await fetch(nil)
    }

    /// Newest first.
    private func fetch(_ predicate: NSPredicate?) async throws -> [SpeakingAttempt] {
        try await context.perform {
            let request = NSFetchRequest<CDSpeakingAttempt>(entityName: "CDSpeakingAttempt")
            request.predicate = predicate
            request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
            return try context.fetch(request).compactMap(Self.attempt(from:))
        }
    }

    private static func attempt(from row: CDSpeakingAttempt) -> SpeakingAttempt? {
        guard let id = UUID(uuidString: row.id), !row.taskID.isEmpty else { return nil }
        let feedback = row.feedbackJSON.flatMap { try? JSONDecoder().decode(SpeakingFeedback.self, from: Data($0.utf8)) }
        return SpeakingAttempt(
            id: id, taskID: SpeakingTaskID(row.taskID), transcript: row.transcript, transcriptEdited: row.transcriptEdited,
            speakingSeconds: row.speakingSeconds, createdAt: row.createdAt ?? .distantPast, feedback: feedback
        )
    }
}
