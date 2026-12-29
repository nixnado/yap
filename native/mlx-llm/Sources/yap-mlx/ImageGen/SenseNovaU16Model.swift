// The SenseNova-U1.6 network, text to image only. Adapted from `Qwen3MoT.swift`, `NEOVisionModel.swift`,
// `FMModules.swift` and `NEOChatModel.swift` in https://github.com/xocialize/sensenova-u1-swift
// (MIT License, Copyright (c) 2026 Xocialize; full text in NOTICE).
//
// The reference is one module with both streams in every layer. Here each stream is its own module, so
// the staged engine can free the one that read the prompt before it loads the one that draws.
import Foundation
import MLX
import MLXNN
import YapMLXCore

// MARK: - Rotary Positions

/// Cosines and sines for a run of tokens: 64 dimensions turn with time, 32 with the row, 32 with the column.
struct SenseNovaU16Rotary {
    private let cos: MLXArray
    private let sin: MLXArray

    init(times: [Int32], rows: [Int32], columns: [Int32]) {
        typealias Dims = SenseNovaU16Dims
        let axes = [
            Self.angles(times, dim: Dims.timeRotaryDim, theta: Dims.timeRotaryTheta),
            Self.angles(rows, dim: Dims.gridRotaryDim, theta: Dims.gridRotaryTheta),
            Self.angles(columns, dim: Dims.gridRotaryDim, theta: Dims.gridRotaryTheta),
        ]
        let angles = concatenated(axes, axis: -1).reshaped([1, 1, times.count, Dims.headDim / 2])
        cos = MLX.cos(angles)
        sin = MLX.sin(angles)
        eval(cos, sin)
    }

    /// The prompt: one step in time per token, no place in the picture.
    static func text(count: Int) -> SenseNovaU16Rotary {
        let zeros = [Int32](repeating: 0, count: count)
        return SenseNovaU16Rotary(times: Array(0..<Int32(count)), rows: zeros, columns: zeros)
    }

    /// The picture: every token at the moment after the prompt.
    static func image(rows: Int, columns: Int, time: Int) -> SenseNovaU16Rotary {
        let tokens = 0..<(rows * columns)
        return SenseNovaU16Rotary(
            times: tokens.map { _ in Int32(time) }, rows: tokens.map { Int32($0 / columns) },
            columns: tokens.map { Int32($0 % columns) })
    }

    private static func angles(_ positions: [Int32], dim: Int, theta: Float) -> MLXArray {
        let exponents = MLXArray(stride(from: 0, to: dim, by: 2).map { Float($0) / Float(dim) })
        let frequencies = 1 / MLX.pow(MLXArray(theta), exponents)
        return MLXArray(positions).asType(.float32).reshaped([-1, 1]) * frequencies.reshaped([1, -1])
    }

    /// `x` is `[1, heads, tokens, 128]`. Each axis turns the first half of its dimensions against the second.
    func apply(_ x: MLXArray) -> MLXArray {
        typealias Dims = SenseNovaU16Dims
        let (time, row) = (Dims.timeRotaryDim, Dims.gridRotaryDim)
        var turned: [MLXArray] = []
        for (start, dim) in [(0, time), (time, row), (time + row, row)] {
            let first = x[.ellipsis, start..<(start + dim / 2)]
            let second = x[.ellipsis, (start + dim / 2)..<(start + dim)]
            let angles = (start / 2)..<((start + dim) / 2)
            let (cos, sin) = (cos[.ellipsis, angles].asType(x.dtype), sin[.ellipsis, angles].asType(x.dtype))
            turned.append(first * cos - second * sin)
            turned.append(second * cos + first * sin)
        }
        return concatenated(turned, axis: -1)
    }
}

// MARK: - Transformer Stream

struct SenseNovaU16KeyValues {
    let keys: MLXArray
    let values: MLXArray
}

final class SenseNovaU16Attention: Module {
    @ModuleInfo(key: "q_proj") var qProj: QuantizedLinear
    @ModuleInfo(key: "k_proj") var kProj: QuantizedLinear
    @ModuleInfo(key: "v_proj") var vProj: QuantizedLinear
    @ModuleInfo(key: "o_proj") var oProj: QuantizedLinear
    // The time half and the picture half of a head have their own norms.
    @ModuleInfo(key: "q_norm") var qNorm: RMSNorm
    @ModuleInfo(key: "k_norm") var kNorm: RMSNorm
    @ModuleInfo(key: "q_norm_hw") var qNormGrid: RMSNorm
    @ModuleInfo(key: "k_norm_hw") var kNormGrid: RMSNorm

    override init() {
        typealias Dims = SenseNovaU16Dims
        let keyValueSize = Dims.numKeyValueHeads * Dims.headDim
        func norm() -> RMSNorm { RMSNorm(dimensions: Dims.headDim / 2, eps: Dims.rmsNormEps) }
        self._qProj.wrappedValue = flux2PreQuantizedLinear(Dims.hiddenSize, Dims.numHeads * Dims.headDim)
        self._kProj.wrappedValue = flux2PreQuantizedLinear(Dims.hiddenSize, keyValueSize)
        self._vProj.wrappedValue = flux2PreQuantizedLinear(Dims.hiddenSize, keyValueSize)
        self._oProj.wrappedValue = flux2PreQuantizedLinear(Dims.numHeads * Dims.headDim, Dims.hiddenSize)
        self._qNorm.wrappedValue = norm()
        self._kNorm.wrappedValue = norm()
        self._qNormGrid.wrappedValue = norm()
        self._kNormGrid.wrappedValue = norm()
        super.init()
    }

    /// Without a `prefix` this is the prompt, where a token sees only earlier ones. With one, picture
    /// tokens see the whole prompt and each other.
    func callAsFunction(
        _ x: MLXArray, rotary: SenseNovaU16Rotary, prefix: SenseNovaU16KeyValues?
    ) -> (output: MLXArray, keyValues: SenseNovaU16KeyValues) {
        typealias Dims = SenseNovaU16Dims
        let count = x.dim(1)

        func heads(_ projected: MLXArray, _ number: Int, _ time: RMSNorm, _ grid: RMSNorm) -> MLXArray {
            let halves = projected.reshaped([1, count, number, Dims.headDim]).split(parts: 2, axis: -1)
            return rotary.apply(
                concatenated([time(halves[0]), grid(halves[1])], axis: -1).transposed(0, 2, 1, 3))
        }
        let queries = heads(qProj(x), Dims.numHeads, qNorm, qNormGrid)
        let own = SenseNovaU16KeyValues(
            keys: heads(kProj(x), Dims.numKeyValueHeads, kNorm, kNormGrid),
            values: vProj(x).reshaped([1, count, Dims.numKeyValueHeads, Dims.headDim]).transposed(0, 2, 1, 3))

        let attended = MLXFast.scaledDotProductAttention(
            queries: queries,
            keys: prefix.map { concatenated([$0.keys, own.keys], axis: 2) } ?? own.keys,
            values: prefix.map { concatenated([$0.values, own.values], axis: 2) } ?? own.values,
            scale: 1 / Float(Dims.headDim).squareRoot(),
            mask: prefix == nil ? .causal : .none)
        return (oProj(attended.transposed(0, 2, 1, 3).reshaped([1, count, Dims.numHeads * Dims.headDim])), own)
    }
}

final class SenseNovaU16Layer: Module {
    @ModuleInfo(key: "self_attn") var attention: SenseNovaU16Attention
    @ModuleInfo(key: "mlp") var mlp: Qwen3TextMLP
    @ModuleInfo(key: "input_layernorm") var inputNorm: RMSNorm
    @ModuleInfo(key: "post_attention_layernorm") var postAttentionNorm: RMSNorm

    override init() {
        typealias Dims = SenseNovaU16Dims
        self._attention.wrappedValue = SenseNovaU16Attention()
        self._mlp.wrappedValue = Qwen3TextMLP(hiddenSize: Dims.hiddenSize, intermediateSize: Dims.intermediateSize)
        self._inputNorm.wrappedValue = RMSNorm(dimensions: Dims.hiddenSize, eps: Dims.rmsNormEps)
        self._postAttentionNorm.wrappedValue = RMSNorm(dimensions: Dims.hiddenSize, eps: Dims.rmsNormEps)
        super.init()
    }

    func callAsFunction(
        _ x: MLXArray, rotary: SenseNovaU16Rotary, prefix: SenseNovaU16KeyValues? = nil
    ) -> (output: MLXArray, keyValues: SenseNovaU16KeyValues) {
        let (attended, keyValues) = attention(inputNorm(x), rotary: rotary, prefix: prefix)
        let hidden = x + attended
        return (hidden + mlp(postAttentionNorm(hidden)), keyValues)
    }
}

// MARK: - Understanding Stream

/// Reads the prompt. Its keys and values in every layer are all the generation stream needs from it.
final class SenseNovaU16TextEncoder: Module {
    @ModuleInfo(key: "embed_tokens") var embedTokens: Embedding
    @ModuleInfo(key: "layers") var layers: [SenseNovaU16Layer]

    override init() {
        typealias Dims = SenseNovaU16Dims
        self._embedTokens.wrappedValue = Embedding(embeddingCount: Dims.vocabSize, dimensions: Dims.hiddenSize)
        self._layers.wrappedValue = (0..<Dims.numLayers).map { _ in SenseNovaU16Layer() }
        super.init()
    }

    func callAsFunction(_ ids: [Int32]) -> [SenseNovaU16KeyValues] {
        let rotary = SenseNovaU16Rotary.text(count: ids.count)
        var hidden = embedTokens(MLXArray(ids, [1, ids.count]))
        var collected: [SenseNovaU16KeyValues] = []
        for (index, layer) in layers.enumerated() {
            let (output, keyValues) = layer(hidden, rotary: rotary)
            hidden = output
            collected.append(keyValues)
            if (index + 1) % 8 == 0 { eval(hidden) }
        }
        eval(collected.flatMap { [$0.keys, $0.values] })
        return collected
    }

    static func load(from directory: URL) throws -> SenseNovaU16TextEncoder {
        let encoder = SenseNovaU16TextEncoder()
        try senseNovaU16Load(.understanding, into: encoder, from: directory)
        return encoder
    }
}

// MARK: - Generation Stream

/// Turns 16 x 16 patches of the noisy picture into one token per 32 x 32 pixels.
final class SenseNovaU16PatchEmbedding: Module {
    @ModuleInfo(key: "patch_embedding") var patchEmbedding: Conv2d
    @ModuleInfo(key: "dense_embedding") var denseEmbedding: Conv2d

    override init() {
        typealias Dims = SenseNovaU16Dims
        self._patchEmbedding.wrappedValue = Conv2d(
            inputChannels: 3, outputChannels: Dims.patchEmbedDim, kernelSize: IntOrPair(Dims.patchSize),
            stride: IntOrPair(Dims.patchSize))
        self._denseEmbedding.wrappedValue = Conv2d(
            inputChannels: Dims.patchEmbedDim, outputChannels: Dims.hiddenSize,
            kernelSize: IntOrPair(Dims.mergeSize), stride: IntOrPair(Dims.mergeSize))
        super.init()
    }

    /// `[1, H, W, 3]` to `[1, tokens, 4096]`.
    func callAsFunction(_ image: MLXArray) -> MLXArray {
        let patches = gelu(patchEmbedding(image))
        let (rows, columns, half) = (patches.dim(1), patches.dim(2), SenseNovaU16Dims.patchEmbedDim / 2)
        // The first half of a patch turns with its column and the second with its row, in float32.
        let turned = concatenated(
            [
                Self.rotate(patches[.ellipsis, 0..<half], count: columns, shape: [1, 1, columns, half / 2]),
                Self.rotate(patches[.ellipsis, half...], count: rows, shape: [1, rows, 1, half / 2]),
            ], axis: -1)
        return denseEmbedding(turned.asType(patches.dtype)).reshaped([1, -1, SenseNovaU16Dims.hiddenSize])
    }

    /// Unlike in the transformer, neighbouring dimensions are the pairs that turn together.
    private static func rotate(_ x: MLXArray, count: Int, shape: [Int]) -> MLXArray {
        let dim = x.dim(-1)
        let exponents = MLXArray(stride(from: 0, to: dim, by: 2).map { Float($0) / Float(dim) })
        let frequencies = 1 / MLX.pow(MLXArray(SenseNovaU16Dims.patchRotaryTheta), exponents)
        let angles = (MLXArray(0..<Int32(count)).asType(.float32).reshaped([-1, 1]) * frequencies.reshaped([1, -1]))
            .reshaped(shape)
        let (cos, sin) = (MLX.cos(angles), MLX.sin(angles))
        let pairs = x.asType(.float32).reshaped(x.shape.dropLast() + [dim / 2, 2])
        let (first, second) = (pairs[.ellipsis, 0], pairs[.ellipsis, 1])
        return stacked([first * cos - second * sin, first * sin + second * cos], axis: -1).reshaped(x.shape)
    }
}

final class SenseNovaU16PatchModel: Module {
    @ModuleInfo(key: "embeddings") var embeddings: SenseNovaU16PatchEmbedding

    override init() {
        self._embeddings.wrappedValue = SenseNovaU16PatchEmbedding()
        super.init()
    }
}

/// Sinusoids (cosines first) of a value from 0 to 1, not multiplied by 1000 as in most models.
final class SenseNovaU16TimestepEmbedder: Module {
    @ModuleInfo(key: "mlp") var mlp: [Linear]

    override init() {
        let hidden = SenseNovaU16Dims.hiddenSize
        self._mlp.wrappedValue = [Linear(SenseNovaU16Dims.timestepFrequencies, hidden), Linear(hidden, hidden)]
        super.init()
    }

    /// One row per token although all are equal: MLX rounds the product of a single row differently.
    func callAsFunction(_ value: Float, tokens: Int) -> MLXArray {
        let half = SenseNovaU16Dims.timestepFrequencies / 2
        let frequencies = MLX.exp(MLXArray((0..<half).map { -log(Float(10_000)) * Float($0) / Float(half) }))
        let angles = MLXArray([Float](repeating: value, count: tokens)).reshaped([-1, 1]) * frequencies.reshaped([1, -1])
        let sinusoids = concatenated([MLX.cos(angles), MLX.sin(angles)], axis: -1).asType(mlp[0].weight.dtype)
        return mlp[1](silu(mlp[0](sinusoids))).expandedDimensions(axis: 0)
    }
}

/// Token states to pixels, instead of a VAE.
final class SenseNovaU16PixelHead: Module {
    @ModuleInfo(key: "conv1") var conv1: Conv2d
    @ModuleInfo(key: "conv2") var conv2: Conv2d

    override init() {
        let hidden = SenseNovaU16Dims.hiddenSize
        self._conv1.wrappedValue = Conv2d(inputChannels: hidden / 4, outputChannels: hidden / 4, kernelSize: 3, padding: 1)
        self._conv2.wrappedValue = Conv2d(
            inputChannels: hidden / 16, outputChannels: SenseNovaU16Dims.pixelHeadOutputs, kernelSize: 3, padding: 1)
        super.init()
    }

    /// `[1, rows, columns, 4096]` to `[1, 32 * rows, 32 * columns, 3]`.
    func callAsFunction(_ tokens: MLXArray) -> MLXArray {
        let wide = gelu(Self.convolve(Self.pixelShuffle(tokens, 2), conv1))
        return Self.pixelShuffle(Self.convolve(Self.pixelShuffle(wide, 2), conv2), 8)
    }

    /// PyTorch's `PixelShuffle`, with channels last.
    private static func pixelShuffle(_ x: MLXArray, _ factor: Int) -> MLXArray {
        let (rows, columns, channels) = (x.dim(1), x.dim(2), x.dim(3) / (factor * factor))
        return x.reshaped([1, rows, columns, channels, factor, factor])
            .transposed(0, 1, 4, 2, 5, 3)
            .reshaped([1, rows * factor, columns * factor, channels])
    }

    /// From 4096 positions on, MLX runs a 3 x 3 convolution of these widths with Winograd, which loses
    /// about 6 % in bfloat16. As a 3D convolution one frame deep it stays exact; the depth dilation has no
    /// effect on one frame, but keeps MLX from splitting it back into 2D (the trick is that of
    /// https://github.com/xocialize/mlx-exact-conv-swift).
    private static func convolve(_ x: MLXArray, _ conv: Conv2d) -> MLXArray {
        guard x.dim(1) * x.dim(2) >= 4096, let bias = conv.bias else { return conv(x) }
        return MLX.conv3d(
            x.expandedDimensions(axis: 1), conv.weight.expandedDimensions(axis: 1), padding: [0, 1, 1],
            dilation: [2, 1, 1]
        ).squeezed(axis: 1) + bias
    }
}

/// Predicts the finished picture from a noisy one and the prompt's keys and values.
final class SenseNovaU16Transformer: Module {
    @ModuleInfo(key: "vision_model_mot_gen") var patchModel: SenseNovaU16PatchModel
    @ModuleInfo(key: "timestep_embedder") var timestepEmbedder: SenseNovaU16TimestepEmbedder
    @ModuleInfo(key: "noise_scale_embedder") var noiseScaleEmbedder: SenseNovaU16TimestepEmbedder
    @ModuleInfo(key: "layers") var layers: [SenseNovaU16Layer]
    @ModuleInfo(key: "norm") var norm: RMSNorm
    @ModuleInfo(key: "fm_head") var pixelHead: SenseNovaU16PixelHead

    override init() {
        typealias Dims = SenseNovaU16Dims
        self._patchModel.wrappedValue = SenseNovaU16PatchModel()
        self._timestepEmbedder.wrappedValue = SenseNovaU16TimestepEmbedder()
        self._noiseScaleEmbedder.wrappedValue = SenseNovaU16TimestepEmbedder()
        self._layers.wrappedValue = (0..<Dims.numLayers).map { _ in SenseNovaU16Layer() }
        self._norm.wrappedValue = RMSNorm(dimensions: Dims.hiddenSize, eps: Dims.rmsNormEps)
        self._pixelHead.wrappedValue = SenseNovaU16PixelHead()
        super.init()
    }

    /// `image` is `[1, H, W, 3]`, and so is the result.
    func callAsFunction(
        _ image: MLXArray, time: Float, noiseScale: Float, canvas: SenseNovaU16Canvas, rotary: SenseNovaU16Rotary,
        prompt: [SenseNovaU16KeyValues]
    ) -> MLXArray {
        let tokens = canvas.tokenCount
        let conditioning = timestepEmbedder(time, tokens: tokens)
            + noiseScaleEmbedder(noiseScale / SenseNovaU16Scheduler.noiseScaleMax, tokens: tokens)
        var hidden = patchModel.embeddings(image) + conditioning
        for (index, layer) in layers.enumerated() {
            hidden = layer(hidden, rotary: rotary, prefix: prompt[index]).output
            if (index + 1) % 8 == 0 { eval(hidden) }
        }
        return pixelHead(norm(hidden).reshaped([1, canvas.tokenRows, canvas.tokenColumns, SenseNovaU16Dims.hiddenSize]))
    }

    static func load(from directory: URL) throws -> SenseNovaU16Transformer {
        let transformer = SenseNovaU16Transformer()
        try senseNovaU16Load(.generation, into: transformer, from: directory)
        return transformer
    }
}

// MARK: - Loading

/// Fills `module` with the tensors of `stage`. All tensors in the folder are checked first; the other
/// stage's are never read from disk.
private func senseNovaU16Load(_ stage: SenseNovaU16Weights.Stage, into module: Module, from directory: URL) throws {
    let configURL = directory.appendingPathComponent("config.json")
    guard let config = try? Data(contentsOf: configURL) else { throw ImageModelError.missingFile(configURL.path) }
    let configProblems = SenseNovaU16Config.problems(in: config)
    guard configProblems.isEmpty else {
        throw ImageModelError.weightLoadFailed("config.json has other values for \(configProblems.joined(separator: ", "))")
    }

    let weights = try flux2LoadSafetensorsDirectory(at: directory)
    if let other = weights.first(where: { $0.value.dtype != .uint32 && $0.value.dtype != .bfloat16 }) {
        throw ImageModelError.weightLoadFailed("\(other.key) is \(other.value.dtype)")
    }
    let problems = SenseNovaU16Weights.problems(
        in: weights.mapValues { .init(isPacked: $0.dtype == .uint32, shape: $0.shape) })
    guard problems.isEmpty else {
        throw ImageModelError.weightLoadFailed(
            "\(problems.count) tensors differ: \(problems.prefix(3).joined(separator: ", "))")
    }

    var mapping: [String: MLXArray] = [:]
    for (key, value) in weights {
        if let place = SenseNovaU16Weights.place(key), place.stage == stage { mapping[place.name] = value }
    }
    try flux2ApplyFlatWeights(into: module, mapping: mapping, component: "\(stage)")
    eval(module.parameters())
}
