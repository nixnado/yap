import Foundation

/// Compatibility boundary for Apple Intelligence action extraction. Foundation Models APIs are
/// intentionally isolated here so older Xcode toolchains can build the app target.
enum AppleIntelligenceActionEngine {
    enum Tier: String, Sendable { case cloud, device }
    static func isAvailable(_ tier: Tier) -> Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return Config.load().system.craft.appleIntelligenceForSummaries && tier == .device
        }
        #endif
        return false
    }
    static var deviceContextSize: Int {
        #if canImport(FoundationModels) && compiler(>=6.3)
        if #available(macOS 26.0, *) { return 8192 }
        #endif
        return 4096
    }
    static func extractOpenLoops(tier: Tier, instructions: String, prompt: String, sample: String,
                                 timeoutSeconds: Double = 30, mayProceed: @escaping @Sendable () -> Bool) async -> String? { nil }
    static func completeBrief(tier: Tier, instructions: String, prompt: String, sample: String,
                              maxTokens: Int = 550, timeoutSeconds: Double = 35,
                              mayProceed: @escaping @Sendable () -> Bool) async -> String? { nil }
}
