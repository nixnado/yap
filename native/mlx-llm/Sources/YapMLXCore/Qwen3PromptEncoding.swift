import Foundation

/// How one image model uses its Qwen3-4B text encoder. FLUX.2-Klein, Z-Image-Turbo and FLUX.3-Image-Klein
/// share the same 4-bit network and differ only in the values here.
public struct Qwen3PromptEncoding: Equatable, Sendable {
    public enum Padding: Equatable, Sendable {
        /// Only the real tokens.
        case none
        /// Right padding up to the token limit.
        case toLimit
        /// Right padding up to the next multiple.
        case toMultiple(Int)
    }

    /// Hidden states to concatenate (0 = embedding output, k = output after layer k-1).
    public let hiddenStateIndices: [Int]
    /// Most tokens a prompt may have, chat template included.
    public let tokenLimit: Int
    public let padding: Padding
    /// Ends the template with the empty `<think>` block of `enable_thinking=False`.
    public let closesThinking: Bool
    /// Gives padding tokens position 1, as Qwen3-VL does, instead of counting on.
    public let padsAtPositionOne: Bool
    public let ropeTheta: Float
    public let qkNormEps: Float
    /// Runs the layers in float32 instead of bfloat16.
    public let computesInFloat32: Bool

    /// Layers to load and run: nothing after the last extracted state is ever read.
    public var activeLayerCount: Int { hiddenStateIndices.max() ?? 0 }
    /// Width of one prompt token as the transformer receives it.
    public var embeddingWidth: Int { hiddenStateIndices.count * Flux2TextEncoderDims.hiddenSize }

    public static let flux2 = Qwen3PromptEncoding(
        hiddenStateIndices: Flux2TextEncoderDims.extractedLayerIndices, tokenLimit: 512, padding: .toLimit,
        closesThinking: true, padsAtPositionOne: false, ropeTheta: 1_000_000, qkNormEps: 1e-6,
        computesInFloat32: false)

    /// The second-to-last of 36 layers, in float32 and without padding.
    public static let zImage = Qwen3PromptEncoding(
        hiddenStateIndices: [35], tokenLimit: 512, padding: .none,
        closesThinking: false, padsAtPositionOne: false, ropeTheta: 1_000_000, qkNormEps: 1e-5,
        computesInFloat32: true)

    /// The language half of Qwen3-VL-4B: eight layers, and padding to a multiple of 80 that the
    /// transformer does see.
    public static let flux3 = Qwen3PromptEncoding(
        hiddenStateIndices: [4, 8, 12, 16, 20, 24, 28, 32], tokenLimit: 4096, padding: .toMultiple(80),
        closesThinking: false, padsAtPositionOne: true, ropeTheta: 5_000_000, qkNormEps: 1e-6,
        computesInFloat32: false)

    public struct Tokens: Equatable, Sendable {
        public let ids: [Int32]
        /// 1 for real tokens, 0 for padding.
        public let mask: [Int32]
        public let positions: [Int32]
    }

    /// Wraps the prompt's own tokens in the Qwen3 chat template, then truncates and pads as the model expects.
    public func frame(promptIDs: [Int32]) -> Tokens {
        let suffix = closesThinking
            ? Flux2TextEncoderDims.chatSuffixIDs
            : Array(Flux2TextEncoderDims.chatSuffixIDs.prefix(Flux2TextEncoderDims.chatTurnSuffixCount))
        var ids = Array((Flux2TextEncoderDims.chatPrefixIDs + promptIDs + suffix).prefix(tokenLimit))
        let real = ids.count
        let length: Int
        switch padding {
        case .none: length = real
        case .toLimit: length = tokenLimit
        case .toMultiple(let multiple): length = min((real + multiple - 1) / multiple * multiple, tokenLimit)
        }
        ids += Array(repeating: Flux2TextEncoderDims.padTokenID, count: length - real)
        return Tokens(
            ids: ids,
            mask: (0..<length).map { $0 < real ? 1 : 0 },
            positions: (0..<length).map { $0 >= real && padsAtPositionOne ? 1 : Int32($0) })
    }
}
