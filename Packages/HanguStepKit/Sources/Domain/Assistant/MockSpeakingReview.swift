import Foundation

/// Offline speaking checks for the built-in assistant (ADR-014). It reads the
/// transcript only and cannot judge meaning or delivery, so it gives no ratings
/// and no level: time used, pace, hint words and the target grammar, plus the parts the
/// recogniser itself was unsure about.
extension MockAssistantProvider {
    public func reviewSpeaking(_ request: SpeakingReviewRequest) async throws -> SpeakingFeedback {
        let task = request.task
        let transcript = request.transcript
        let khmer = request.language == .khmer
        var checks: [SpeakingFeedback.Check] = []
        func check(_ name: String, _ passed: Bool?, _ english: String, _ km: String) {
            checks.append(.init(name: name, passed: passed, comment: khmer ? km : english))
        }

        let spoken = Int(request.speakingSeconds.rounded())
        check("Time used", request.speakingSeconds * 2 >= Double(task.answerSeconds),
              "You spoke for \(spoken) of \(task.answerSeconds) seconds. Aim to use at least half of the time.",
              "អ្នកបាននិយាយ \(spoken) វិនាទី ក្នុងចំណោម \(task.answerSeconds) វិនាទី។ ព្យាយាមប្រើយ៉ាងហោចណាស់ពាក់កណ្តាលនៃពេលវេលា។")

        if request.speakingSeconds > 0 {
            let pace = Int((Double(SpeakingText.syllableCount(transcript)) / request.speakingSeconds * 60).rounded())
            check("Pace", nil,
                  "About \(pace) syllables per minute, counted from the recognised text.",
                  "ប្រហែល \(pace) ព្យាង្គក្នុងមួយនាទី រាប់ពីអត្ថបទដែលបានស្គាល់។")
        }

        // A corrected transcript may no longer contain a part the recogniser doubted.
        let unclear = request.unclearPhrases?.filter { transcript.contains($0) }
        if let unclear, !unclear.isEmpty {
            let list = unclear.map { "“\($0)”" }.joined(separator: ", ")
            check("Unclear parts", nil,
                  "The device was not sure what you said here: \(list). Listen to your recording at these places. It can also miss unclear words.",
                  "ឧបករណ៍មិនប្រាកដថាអ្នកបាននិយាយអ្វីត្រង់នេះ៖ \(list)។ សូមស្តាប់សំឡេងថតរបស់អ្នកត្រង់កន្លែងទាំងនេះ។ វាក៏អាចមើលរំលងពាក្យដែលមិនច្បាស់ផងដែរ។")
        }

        let missing = task.hints.filter { !SpeakingText.contains(transcript, anyOf: $0.match) }.map(\.korean)
        let used = task.hints.count - missing.count
        let missingList = missing.joined(separator: ", ")
        check("Hint words", used * 2 >= task.hints.count,
              missing.isEmpty ? "You used all \(task.hints.count) hint words." : "You used \(used) of \(task.hints.count) hint words. Not heard: \(missingList).",
              missing.isEmpty ? "អ្នកបានប្រើពាក្យជំនួយទាំង \(task.hints.count)។" : "អ្នកបានប្រើពាក្យជំនួយ \(used) ក្នុងចំណោម \(task.hints.count)។ មិនបានឮ៖ \(missingList)។")

        let grammar = SpeakingText.contains(transcript, anyOf: task.grammar.match)
        check("Target grammar", grammar,
              grammar ? "\(task.grammar.pattern) was heard in your answer." : "\(task.grammar.pattern) was not heard. Try to use it once.",
              grammar ? "បានឮ \(task.grammar.pattern) ក្នុងចម្លើយរបស់អ្នក។" : "មិនបានឮ \(task.grammar.pattern) ទេ។ សូមព្យាយាមប្រើវាម្តង។")

        let graded = checks.filter { $0.passed != nil }
        let passed = graded.filter { $0.passed == true }.count
        let summary = khmer
            ? "ការពិនិត្យក្រៅបណ្តាញ: \(passed)/\(graded.count) ត្រឹមត្រូវ។ ប្រៀបធៀបជាមួយចម្លើយគំរូ។ ការបញ្ចេញសំឡេងមិនត្រូវបានវាយតម្លៃទេ។"
            : "Offline checks: \(passed) of \(graded.count) passed. Compare with the model answer. Pronunciation is not graded."
        return SpeakingFeedback(providerName: name, language: request.language, checks: checks, criteria: [], verdict: nil, corrections: [], improvedAnswer: nil, summary: summary, unclearPhrases: unclear)
    }
}
