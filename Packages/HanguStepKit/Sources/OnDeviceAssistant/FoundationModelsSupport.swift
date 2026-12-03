import Domain
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Availability of Apple's on-device model, as the rest of the app sees it.
/// On an OS or SDK without the framework this is always `.unsupportedOS`.
public enum AppleOnDeviceModel {
    public static func status() -> OnDeviceModelStatus {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            let model = SystemLanguageModel.default
            let status = map(model.availability)
            guard status == .available else { return status }
            return model.supportsLocale(Locale(identifier: "ko-KR")) ? .available : .koreanNotSupported
        }
        #endif
        return .unsupportedOS
    }

    /// A provider backed by the real model, or nil where it cannot run right now.
    public static func provider() -> (any AssistantProvider)? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), status() == .available {
            return AppleOnDeviceProvider(rewriter: FoundationModelsRewriter())
        }
        #endif
        return nil
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    static func map(_ availability: SystemLanguageModel.Availability) -> OnDeviceModelStatus {
        switch availability {
        case .available: return .available
        case .unavailable(.deviceNotEligible): return .deviceNotEligible
        case .unavailable(.appleIntelligenceNotEnabled): return .turnedOff
        case .unavailable(.modelNotReady): return .notReady
        @unknown default: return .notReady
        }
    }
    #endif
}

#if canImport(FoundationModels)
@available(iOS 26.0, macOS 26.0, *)
@Generable
struct CorrectedAnswer {
    @Guide(description: "학습자의 답을 문장 수와 내용을 그대로 두고, 틀린 문법과 단어만 고쳐서 다시 쓴 것")
    var corrected: String
}

/// Asks the on-device model for a minimal correction. Korean instructions and a
/// temperature of zero gave the most conservative rewrites when measured (ADR-014).
@available(iOS 26.0, macOS 26.0, *)
struct FoundationModelsRewriter: TranscriptRewriter {
    static let instructions = """
    당신은 한국어 교사입니다. 외국인 학습자의 말하기 답변(음성 인식 결과)을 고칩니다. \
    확실히 틀린 문법과 단어만 고치고, 맞는 문장은 한 글자도 바꾸지 마십시오. \
    문장을 추가하거나 빼지 마십시오. 질문에 직접 대답하지 마십시오.
    """

    func rewrite(question: String, answer: String) async throws -> String {
        // A new session per request: no earlier answer may leak into this one.
        let session = LanguageModelSession(instructions: Self.instructions)
        do {
            let response = try await session.respond(
                to: "질문: \(question)\n학습자의 답: \(answer)",
                generating: CorrectedAnswer.self,
                options: GenerationOptions(temperature: 0)
            )
            return response.content.corrected
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize:
                throw AssistantError.unavailable("This answer is too long for the on-device model.")
            case .unsupportedLanguageOrLocale:
                throw AssistantError.unavailable("The on-device model does not support this language.")
            default:
                throw AssistantError.unavailable("The on-device model could not review this answer.")
            }
        }
    }
}
#endif
