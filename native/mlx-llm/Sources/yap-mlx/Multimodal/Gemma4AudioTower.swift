import Foundation
import MLX
import MLXNN

// The Gemma 4 E2B / E4B audio encoder: a conformer over log-mel frames.
//
// mlx-swift-lm 3.33.0 has this encoder (`Gemma4AudioModel`), but as `package` code that only its
// EmbeddingGemma 2 uses, and its `Gemma4` drops the audio weights on load. This is the same network,
// adapted from `Libraries/MLXLMCommon/Models/Gemma4Encoders.swift` (MIT License, Copyright (c) 2024
// ml-explore). Delete it once upstream's `Gemma4` accepts audio.

struct Gemma4AudioConfiguration: Decodable {
    let hiddenSize: Int
    let layers: Int
    let heads: Int
    let normEps: Float
    let outputSize: Int
    let subsamplingChannels: [Int]
    let kernelSize: Int
    let chunkSize: Int
    let contextLeft: Int
    let contextRight: Int
    let logitCap: Float
    let residualWeight: Float
    let clippingLimit: Float
    let clipsLinears: Bool

    enum CodingKeys: String, CodingKey {
        case hiddenSize = "hidden_size"
        case layers = "num_hidden_layers"
        case heads = "num_attention_heads"
        case normEps = "rms_norm_eps"
        case outputSize = "output_proj_dims"
        case subsamplingChannels = "subsampling_conv_channels"
        case kernelSize = "conv_kernel_size"
        case chunkSize = "attention_chunk_size"
        case contextLeft = "attention_context_left"
        case contextRight = "attention_context_right"
        case logitCap = "attention_logit_cap"
        case residualWeight = "residual_weight"
        case clippingLimit = "gradient_clipping"
        case clipsLinears = "use_clipped_linears"
    }
}

/// `audio_tower` and `embed_audio`: mel frames in, soft tokens in the text model's embedding space out.
final class Gemma4AudioStack: Module {
    @ModuleInfo(key: "audio_tower") private var tower: AudioTower
    @ModuleInfo(key: "embed_audio") private var embedder: AudioEmbedder

    init(_ config: Gemma4AudioConfiguration, textHiddenSize: Int) {
        _tower.wrappedValue = AudioTower(config)
        _embedder.wrappedValue = AudioEmbedder(config, textHiddenSize: textHiddenSize)
        super.init()
    }

    /// `[frames, mel bins]` to `[soft tokens, text hidden size]`.
    func callAsFunction(_ mel: MLXArray) -> MLXArray {
        embedder(tower(mel.expandedDimensions(axis: 0)))[0]
    }
}

private final class AudioEmbedder: Module {
    @ModuleInfo(key: "embedding_projection") private var projection: Linear
    private let eps: Float

    init(_ config: Gemma4AudioConfiguration, textHiddenSize: Int) {
        eps = config.normEps
        _projection.wrappedValue = Linear(config.outputSize, textHiddenSize, bias: false)
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        projection(MLXFast.rmsNorm(x, weight: MLXArray.mlxNone, eps: eps))
    }
}

private final class AudioTower: Module {
    private let config: Gemma4AudioConfiguration
    @ModuleInfo(key: "subsample_conv_projection") private var subsample: Subsample
    @ModuleInfo(key: "layers") private var layers: [ConformerLayer]
    @ModuleInfo(key: "output_proj") private var output: Linear

    init(_ config: Gemma4AudioConfiguration) {
        self.config = config
        _subsample.wrappedValue = Subsample(config)
        _layers.wrappedValue = (0..<config.layers).map { _ in ConformerLayer(config) }
        _output.wrappedValue = Linear(config.hiddenSize, config.outputSize, bias: true)
        super.init()
    }

    func callAsFunction(_ frames: MLXArray) -> MLXArray {
        var hidden = subsample(frames)
        let positions = relativePositions().asType(hidden.dtype)
        let mask = Attention.visibleKeys(length: hidden.dim(1), config: config)
        for layer in layers { hidden = layer(hidden, positions: positions, mask: mask) }
        return output(hidden)
    }

    /// `[sin | cos]` rows for distances from half the context down to 0.
    private func relativePositions() -> MLXArray {
        let half = config.hiddenSize / 2
        let context = config.chunkSize + config.contextLeft - 1 + config.contextRight
        let step = log(10_000.0) / Double(max(half - 1, 1))
        let timescales = MLXArray((0..<half).map { Float(exp(Double($0) * -step)) })
        let distances = MLXArray((0...context / 2).reversed().map { Float($0) })
        let angles = distances.expandedDimensions(axis: -1) * timescales
        return concatenated([sin(angles), cos(angles)], axis: -1)
    }
}

/// Two stride-2 convolutions over time and frequency, then a projection to the hidden size.
private final class Subsample: Module {
    @ModuleInfo(key: "layer0") private var layer0: ConvLayer
    @ModuleInfo(key: "layer1") private var layer1: ConvLayer
    @ModuleInfo(key: "input_proj_linear") private var projection: Linear

    init(_ config: Gemma4AudioConfiguration) {
        let channels = config.subsamplingChannels
        _layer0.wrappedValue = ConvLayer(from: 1, to: channels[0], eps: config.normEps)
        _layer1.wrappedValue = ConvLayer(from: channels[0], to: channels[1], eps: config.normEps)
        // 128 mel bins, halved twice.
        _projection.wrappedValue = Linear(32 * channels[1], config.hiddenSize, bias: false)
        super.init()
    }

    func callAsFunction(_ frames: MLXArray) -> MLXArray {
        let hidden = layer1(layer0(frames.expandedDimensions(axis: -1)))
        return projection(hidden.reshaped(hidden.dim(0), hidden.dim(1), -1))
    }

    final class ConvLayer: Module {
        @ModuleInfo(key: "conv") private var conv: Conv2d
        @ModuleInfo(key: "norm") private var norm: ScaleNorm

        init(from input: Int, to output: Int, eps: Float) {
            _conv.wrappedValue = Conv2d(
                inputChannels: input, outputChannels: output, kernelSize: 3, stride: 2, padding: 1, bias: false)
            _norm.wrappedValue = ScaleNorm(output, eps: eps)
            super.init()
        }

        func callAsFunction(_ x: MLXArray) -> MLXArray {
            relu(norm(conv(x.asType(conv.weight.dtype))))
        }
    }

    /// Layer norm with a scale and no bias.
    final class ScaleNorm: Module {
        @ParameterInfo(key: "weight") private var weight: MLXArray
        private let eps: Float

        init(_ size: Int, eps: Float) {
            _weight.wrappedValue = MLXArray.ones([size])
            self.eps = eps
            super.init()
        }

        func callAsFunction(_ x: MLXArray) -> MLXArray {
            MLXFast.layerNorm(x, weight: weight, bias: nil, eps: eps)
        }
    }
}

/// RMS norm computed in float32 whatever the activation type is.
private final class FloatRMSNorm: Module {
    @ParameterInfo(key: "weight") private var weight: MLXArray
    private let eps: Float

    init(_ config: Gemma4AudioConfiguration) {
        _weight.wrappedValue = MLXArray.ones([config.hiddenSize])
        eps = config.normEps
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        MLXFast.rmsNorm(x.asType(.float32), weight: weight.asType(.float32), eps: eps).asType(x.dtype)
    }
}

/// A linear layer whose input and output are clipped to ranges stored in the checkpoint.
private final class ClippedLinear: Module {
    @ModuleInfo(key: "linear") private var linear: Linear
    @ParameterInfo(key: "input_min") private var inputMin: MLXArray?
    @ParameterInfo(key: "input_max") private var inputMax: MLXArray?
    @ParameterInfo(key: "output_min") private var outputMin: MLXArray?
    @ParameterInfo(key: "output_max") private var outputMax: MLXArray?

    init(_ input: Int, _ output: Int, clips: Bool) {
        _linear.wrappedValue = Linear(input, output, bias: false)
        if clips {
            _inputMin.wrappedValue = MLXArray(-Float.infinity)
            _inputMax.wrappedValue = MLXArray(Float.infinity)
            _outputMin.wrappedValue = MLXArray(-Float.infinity)
            _outputMax.wrappedValue = MLXArray(Float.infinity)
        }
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        var x = x
        if let inputMin, let inputMax { x = clip(x, min: inputMin, max: inputMax) }
        x = linear(x)
        if let outputMin, let outputMax { x = clip(x, min: outputMin, max: outputMax) }
        return x
    }
}

/// Local attention in chunks, with a relative position bias and a soft cap on the logits.
private final class Attention: Module {
    @ModuleInfo(key: "q_proj") private var query: ClippedLinear
    @ModuleInfo(key: "k_proj") private var key: ClippedLinear
    @ModuleInfo(key: "v_proj") private var value: ClippedLinear
    @ModuleInfo(key: "post") private var post: ClippedLinear
    @ModuleInfo(key: "relative_k_proj") private var relativeKey: Linear
    @ParameterInfo(key: "per_dim_scale") private var perDimScale: MLXArray

    private let heads: Int
    private let headSize: Int
    private let chunk: Int
    private let past: Int
    private let future: Int
    private let context: Int
    private let queryScale: Float
    private let keyScale: Float
    private let cap: Float

    init(_ config: Gemma4AudioConfiguration) {
        heads = config.heads
        headSize = config.hiddenSize / config.heads
        chunk = config.chunkSize
        past = config.contextLeft - 1
        future = config.contextRight
        context = chunk + past + future
        queryScale = pow(Float(headSize), -0.5) / log(2)
        keyScale = log(1 + exp(Float(1))) / log(2)
        cap = config.logitCap
        func projection() -> ClippedLinear {
            ClippedLinear(config.hiddenSize, config.hiddenSize, clips: config.clipsLinears)
        }
        _query.wrappedValue = projection()
        _key.wrappedValue = projection()
        _value.wrappedValue = projection()
        _post.wrappedValue = projection()
        _relativeKey.wrappedValue = Linear(config.hiddenSize, config.hiddenSize, bias: false)
        _perDimScale.wrappedValue = MLXArray.zeros([headSize])
        super.init()
    }

    /// The keys each query may see, `[blocks, chunk, context]`.
    static func visibleKeys(length: Int, config: Gemma4AudioConfiguration) -> MLXArray {
        let (chunk, past, future) = (config.chunkSize, config.contextLeft - 1, config.contextRight)
        let blocks = (length + chunk - 1) / chunk
        let row = MLXArray(0..<chunk).reshaped(1, chunk, 1)
        let column = MLXArray(0..<chunk + past + future).reshaped(1, 1, -1)
        let key = MLXArray(0..<blocks).reshaped(blocks, 1, 1) * chunk - past + column
        let distance = row + past - column
        let window =
            ((distance .>= 0) .&& (distance .< past)) .|| ((distance .< 0) .&& (distance .> -future))
        return window .&& (key .>= 0) .&& (key .< length)
    }

    func callAsFunction(_ x: MLXArray, positions: MLXArray, mask: MLXArray) -> MLXArray {
        let (batch, length) = (x.dim(0), x.dim(1))
        let blocks = (length + chunk - 1) / chunk
        func split(_ x: MLXArray) -> MLXArray { x.asType(.float32).reshaped(batch, length, heads, headSize) }

        let scale = queryScale * logAddExp(perDimScale.asType(.float32), MLXArray(Float(0)))
        let queries = MLX.padded(split(query(x)) * scale, widths: [0, .init((0, blocks * chunk - length)), 0, 0])
            .reshaped(batch, blocks, chunk, heads, headSize)
            .transposed(0, 3, 1, 2, 4)
        let keys = windows(split(key(x)) * keyScale, blocks: blocks)
        let values = windows(split(value(x)), blocks: blocks)
        let relative = relativeKey(positions).asType(.float32).reshaped(-1, heads, headSize).transposed(1, 2, 0)

        let bias = matmul(queries.reshaped(batch, heads, -1, headSize), relative)
            .reshaped(batch, heads, blocks, chunk, -1)
        var scores = matmul(queries, keys.transposed(0, 1, 2, 4, 3)) + shifted(bias)
        scores = tanh(scores / cap) * cap
        scores = MLX.where(mask, scores, MLXArray(Float(-1e9)))

        let attended = matmul(softmax(scores, axis: -1), values)
            .transposed(0, 2, 3, 1, 4)
            .reshaped(batch, blocks * chunk, -1)[0..., 0..<length, 0...]
        return post(attended.asType(x.dtype))
    }

    /// Overlapping windows of keys or values, one per chunk of queries: `[B, heads, blocks, context, D]`.
    private func windows(_ x: MLXArray, blocks: Int) -> MLXArray {
        let padded = MLX.padded(x, widths: [0, .init((past, future + chunk - 1)), 0, 0])
        let starts = MLXArray(0..<blocks).reshaped(blocks, 1) * chunk
        let indices = (starts + MLXArray(0..<context)).flattened()
        return padded.take(indices, axis: 1)
            .reshaped(x.dim(0), blocks, context, heads, headSize)
            .transposed(0, 3, 1, 2, 4)
    }

    /// The relative shift of blocked attention: row `r` of the bias moves `r` keys to the right.
    private func shifted(_ x: MLXArray) -> MLXArray {
        let lead = [x.dim(0), x.dim(1), x.dim(2)]
        return MLX.padded(x, widths: [0, 0, 0, 0, .init((0, context + 1 - x.dim(4)))])
            .reshaped(lead + [chunk * (context + 1)])[.ellipsis, 0..<chunk * context]
            .reshaped(lead + [chunk, context])
    }
}

private final class FeedForward: Module {
    @ModuleInfo(key: "ffw_layer_1") private var expand: ClippedLinear
    @ModuleInfo(key: "ffw_layer_2") private var contract: ClippedLinear
    @ModuleInfo(key: "pre_layer_norm") private var preNorm: FloatRMSNorm
    @ModuleInfo(key: "post_layer_norm") private var postNorm: FloatRMSNorm
    private let limit: Float
    private let residualWeight: Float

    init(_ config: Gemma4AudioConfiguration) {
        _expand.wrappedValue = ClippedLinear(config.hiddenSize, config.hiddenSize * 4, clips: config.clipsLinears)
        _contract.wrappedValue = ClippedLinear(config.hiddenSize * 4, config.hiddenSize, clips: config.clipsLinears)
        _preNorm.wrappedValue = FloatRMSNorm(config)
        _postNorm.wrappedValue = FloatRMSNorm(config)
        limit = config.clippingLimit
        residualWeight = config.residualWeight
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        let hidden = contract(silu(expand(preNorm(clip(x, min: -limit, max: limit)))))
        return postNorm(clip(hidden, min: -limit, max: limit)) * residualWeight + x
    }
}

/// A causal depthwise convolution between two linears, the first one gated.
private final class LightConvolution: Module {
    @ModuleInfo(key: "linear_start") private var start: ClippedLinear
    @ModuleInfo(key: "linear_end") private var end: ClippedLinear
    @ModuleInfo(key: "depthwise_conv1d") private var depthwise: Conv1d
    @ModuleInfo(key: "pre_layer_norm") private var preNorm: FloatRMSNorm
    @ModuleInfo(key: "conv_norm") private var convNorm: FloatRMSNorm
    private let limit: Float
    private let leftPad: Int

    init(_ config: Gemma4AudioConfiguration) {
        let size = config.hiddenSize
        _start.wrappedValue = ClippedLinear(size, size * 2, clips: config.clipsLinears)
        _end.wrappedValue = ClippedLinear(size, size, clips: config.clipsLinears)
        _depthwise.wrappedValue = Conv1d(
            inputChannels: size, outputChannels: size, kernelSize: config.kernelSize, groups: size, bias: false)
        _preNorm.wrappedValue = FloatRMSNorm(config)
        _convNorm.wrappedValue = FloatRMSNorm(config)
        limit = config.clippingLimit
        leftPad = config.kernelSize - 1
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        let gates = start(preNorm(x)).split(parts: 2, axis: -1)
        let gated = MLX.padded(gates[0] * sigmoid(gates[1]), widths: [0, .init((leftPad, 0)), 0])
        let hidden = clip(depthwise(gated), min: -limit, max: limit)
        return end(silu(convNorm(hidden))) + x
    }
}

private final class ConformerLayer: Module {
    @ModuleInfo(key: "feed_forward1") private var feedForward1: FeedForward
    @ModuleInfo(key: "feed_forward2") private var feedForward2: FeedForward
    @ModuleInfo(key: "self_attn") private var attention: Attention
    @ModuleInfo(key: "lconv1d") private var convolution: LightConvolution
    @ModuleInfo(key: "norm_pre_attn") private var preNorm: FloatRMSNorm
    @ModuleInfo(key: "norm_post_attn") private var postNorm: FloatRMSNorm
    @ModuleInfo(key: "norm_out") private var outNorm: FloatRMSNorm
    private let limit: Float

    init(_ config: Gemma4AudioConfiguration) {
        _feedForward1.wrappedValue = FeedForward(config)
        _feedForward2.wrappedValue = FeedForward(config)
        _attention.wrappedValue = Attention(config)
        _convolution.wrappedValue = LightConvolution(config)
        _preNorm.wrappedValue = FloatRMSNorm(config)
        _postNorm.wrappedValue = FloatRMSNorm(config)
        _outNorm.wrappedValue = FloatRMSNorm(config)
        limit = config.clippingLimit
        super.init()
    }

    func callAsFunction(_ x: MLXArray, positions: MLXArray, mask: MLXArray) -> MLXArray {
        let residual = feedForward1(x)
        var hidden = preNorm(clip(residual, min: -limit, max: limit))
        hidden = clip(attention(hidden, positions: positions, mask: mask), min: -limit, max: limit)
        hidden = feedForward2(convolution(postNorm(hidden) + residual))
        return outNorm(clip(hidden, min: -limit, max: limit))
    }
}
