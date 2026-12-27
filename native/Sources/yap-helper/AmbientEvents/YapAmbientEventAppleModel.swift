import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif
#if canImport(YapCore)
import YapCore
#endif

/// The second look of Ambient Events, by the model that is part of macOS and iOS. It runs on this
/// device: `SystemLanguageModel` is the only one asked, never the one in Apple's cloud.
///
/// In the two app targets only (`native/Sources/yap-helper/AmbientEvents` and `ios/Yap/Services`, the
/// same file), so that no extension carries a language model.
struct YapAmbientEventAppleModel: AmbientEventJudge, AmbientEventWordExpander {
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    func verdict(on question: AmbientEventQuestion) async -> AmbientEventVerdict {
        // It reads. It does not hear.
        guard question.clip == nil else { return .unavailable }
        switch await answer(question.instructions, question.prompt, maxTokens: 6) {
        case .success(let text): return question.verdict(text)
        // Its kind is all there is to say of an error: the description can quote what was said.
        case .failure(.guardrail), .failure(.refusal), .failure(.unsupportedLanguage): return .refused
        case .failure: return .unavailable
        }
    }

    func related(to terms: [String]) async -> [String] {
        let terms = terms.prefix(8).joined(separator: ", ")
        guard !terms.isEmpty, case .success(let text) = await answer(AmbientEventWords.instructions, terms + ":", maxTokens: 80)
        else { return [] }
        return AmbientEventWords.read(text)
    }

    private func answer(_ instructions: String, _ prompt: String, maxTokens: Int) async -> Result<String, YapCatchUpFailure> {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else { return .failure(.engineUnavailable) }
            do {
                // A session of its own each time: what one line said is never context for the next.
                let session = LanguageModelSession(model: .default, instructions: instructions)
                let options = (AmbientEventGreedy.self as any AmbientEventOptions.Type).make(maxTokens)
                return .success(try await session.respond(to: prompt, options: options).content)
            } catch {
                return .failure(Task.isCancelled ? .cancelled : .classify(String(reflecting: error)))
            }
        }
        #endif
        return .failure(.unsupportedOS)
    }
}

#if canImport(FoundationModels)
/// `init(sampling:)` is the spelling both SDKs have. The newer one calls it deprecated, so it is
/// reached through a protocol: the same call, without a warning on either.
@available(macOS 26.0, iOS 26.0, *)
private protocol AmbientEventOptions {
    static func make(_ maxTokens: Int) -> GenerationOptions
}

@available(macOS 26.0, iOS 26.0, *)
private enum AmbientEventGreedy: AmbientEventOptions {
    @available(*, deprecated, message: "GenerationOptions(sampling:), for the older SDK")
    static func make(_ maxTokens: Int) -> GenerationOptions {
        GenerationOptions(sampling: .greedy, temperature: nil, maximumResponseTokens: maxTokens)
    }
}
#endif
