import Foundation
import NaturalLanguage
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Shared Apple Intelligence (`FoundationModels`) backend for background action-item extraction
/// and meeting briefs.
///
/// Strictly app-target only (never linked into extensions) and dual-toolchain safe across both
/// Xcode 26.3 (Swift 6.2.4) and Xcode 27.3 (Swift 6.4+):
/// - Uses runtime `DynamicGenerationSchema` / `GenerationSchema` instead of `@Generable`.
/// - Gates `PrivateCloudComputeLanguageModel` behind `#if compiler(>=6.4)`, `#available(macOS 27.0, *)`,
///   and `YapMakimaAppleEngine.mayUseCloud` (`com.apple.developer.private-cloud-compute` entitlement).
/// - Re-checks `mayProceed()` (Privacy Lock + Vault + forgotten state) before AND after every call.
/// - Never logs raw transcript text or error bodies that could quote user speech.
enum AppleIntelligenceActionEngine {
    enum Tier: String, Sendable {
        case cloud
        case device
    }

    static func isAvailable(_ tier: Tier, config: Config = Config.load()) -> Bool {
        guard config.system.craft.appleIntelligenceForSummaries else { return false }
        #if canImport(FoundationModels)
        switch tier {
        case .device:
            guard #available(macOS 26.0, *) else { return false }
            return SystemLanguageModel.default.isAvailable
        case .cloud:
            #if compiler(>=6.4)
            guard #available(macOS 27.0, *), YapMakimaAppleEngine.mayUseCloud else { return false }
            let cloud = PrivateCloudComputeLanguageModel()
            guard case .available = cloud.availability else { return false }
            return !cloud.quotaUsage.isLimitReached
            #else
            return false
            #endif
        }
        #else
        return false
        #endif
    }

    static var deviceContextSize: Int {
        #if canImport(FoundationModels) && compiler(>=6.3)
        if #available(macOS 26.0, *) {
            return SystemLanguageModel.default.contextSize
        }
        #endif
        return 4_096
    }

    /// Extracts structured open-loop JSON (`{"items":[{"turn","task","person","due"}]}`) using
    /// Apple Intelligence with constrained `GenerationSchema` decoding.
    static func extractOpenLoops(
        tier: Tier,
        instructions: String,
        prompt: String,
        sample: String,
        timeoutSeconds: Double = 30,
        mayProceed: @escaping @Sendable () -> Bool
    ) async -> String? {
        guard mayProceed(), isAvailable(tier) else { return nil }
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else { return nil }
        if tier == .device, let language = dominantLanguage(of: sample),
           !SystemLanguageModel.default.supportsLocale(Locale(identifier: language))
        {
            return nil
        }
        let result: String? = await withTimeout(seconds: timeoutSeconds) {
            guard mayProceed() else { return nil }
            do {
                guard let session = makeSession(tier: tier, instructions: instructions) else { return nil }
                let schema = try openLoopSchema()
                let options = (ActionEngineGreedy.self as any ActionEngineOptions.Type).make(320)
                let response = try await session.respond(to: prompt, schema: schema, options: options)
                guard mayProceed() else { return nil }
                return response.content.jsonString
            } catch {
                return nil
            }
        }
        guard mayProceed() else { return nil }
        return result
        #else
        return nil
        #endif
    }

    /// Generates a structured plain-text meeting brief (`SUMMARY / EVENTS / DECISIONS / ...`).
    static func completeBrief(
        tier: Tier,
        instructions: String,
        prompt: String,
        sample: String,
        maxTokens: Int = 550,
        timeoutSeconds: Double = 35,
        mayProceed: @escaping @Sendable () -> Bool
    ) async -> String? {
        guard mayProceed(), isAvailable(tier) else { return nil }
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else { return nil }
        if tier == .device, let language = dominantLanguage(of: sample),
           !SystemLanguageModel.default.supportsLocale(Locale(identifier: language))
        {
            return nil
        }
        let result: String? = await withTimeout(seconds: timeoutSeconds) {
            guard mayProceed() else { return nil }
            do {
                guard let session = makeSession(tier: tier, instructions: instructions) else { return nil }
                let options = GenerationOptions(temperature: 0.1, maximumResponseTokens: maxTokens)
                let response = try await session.respond(to: prompt, options: options)
                guard mayProceed() else { return nil }
                return response.content
            } catch {
                return nil
            }
        }
        guard mayProceed() else { return nil }
        return result
        #else
        return nil
        #endif
    }

    // MARK: - Helpers

    private static func dominantLanguage(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(1_500)))
        guard let (lang, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              lang != .undetermined, confidence > 0.8
        else { return nil }
        return lang.rawValue
    }

    private static func withTimeout<T: Sendable>(
        seconds: Double,
        operation: @escaping @Sendable () async -> T?
    ) async -> T? {
        let clamped = max(1.0, seconds)
        return await withTaskGroup(of: T?.self) { group in
            group.addTask { await operation() }
            group.addTask {
                try? await Task.sleep(for: .seconds(clamped))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private static func makeSession(tier: Tier, instructions: String) -> LanguageModelSession? {
        switch tier {
        case .device:
            let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
            return LanguageModelSession(model: model, instructions: instructions)
        case .cloud:
            #if compiler(>=6.4)
            guard #available(macOS 27.0, *), YapMakimaAppleEngine.mayUseCloud else { return nil }
            let cloud = PrivateCloudComputeLanguageModel()
            guard case .available = cloud.availability, !cloud.quotaUsage.isLimitReached else { return nil }
            return LanguageModelSession(model: cloud, instructions: instructions)
            #else
            return nil
            #endif
        }
    }

    @available(macOS 26.0, *)
    private static func openLoopSchema() throws -> GenerationSchema {
        func prop(_ name: String, _ desc: String, _ schema: DynamicGenerationSchema) -> DynamicGenerationSchema.Property {
            DynamicGenerationSchema.Property(name: name, description: desc, schema: schema)
        }
        let text = DynamicGenerationSchema(type: String.self)
        let item = DynamicGenerationSchema(name: "ActionItem", properties: [
            prop("turn", "Exact turn ID like t3 where You committed or accepted the request", text),
            prop("task", "Self-contained imperative task (3-14 words, no pronouns or filler)", text),
            prop("person", "Other person's real name if applicable, else empty string", text),
            prop("due", "Explicit day or time stated in the conversation, else empty string", text),
        ])
        let list = DynamicGenerationSchema(
            arrayOf: DynamicGenerationSchema(referenceTo: "ActionItem"),
            minimumElements: 0,
            maximumElements: 5
        )
        let root = DynamicGenerationSchema(name: "OpenLoopExtraction", properties: [
            prop("items", "Only clear, concrete future commitments by You; empty array if none", list),
        ])
        return try GenerationSchema(root: root, dependencies: [item])
    }
    #endif
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
private protocol ActionEngineOptions {
    static func make(_ maxTokens: Int) -> GenerationOptions
}

@available(macOS 26.0, *)
private enum ActionEngineGreedy: ActionEngineOptions {
    @available(*, deprecated, message: "GenerationOptions(sampling:), for older SDK compatibility")
    static func make(_ maxTokens: Int) -> GenerationOptions {
        GenerationOptions(sampling: .greedy, temperature: nil, maximumResponseTokens: maxTokens)
    }
}
#endif
