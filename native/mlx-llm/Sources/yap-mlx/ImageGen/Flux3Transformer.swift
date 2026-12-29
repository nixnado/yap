import Foundation
import MLX
import MLXNN
import YapMLXCore

struct Flux3Rotary {
    let cos: MLXArray
    let sin: MLXArray

    init(_ ids: [[Double]]) {
        let table = Flux3RoPE.table(ids)
        cos = MLXArray(table.cos, [ids.count, Flux3KleinDims.headDim / 2])
        sin = MLXArray(table.sin, [ids.count, Flux3KleinDims.headDim / 2])
    }
}

final class Flux3TimestepEmbedder: Module {
    @ModuleInfo(key: "linear_1") var linear1: QuantizedLinear
    @ModuleInfo(key: "linear_2") var linear2: QuantizedLinear

    override init() {
        self._linear1.wrappedValue = flux2PreQuantizedLinear(Flux3KleinDims.timestepChannels, Flux3KleinDims.innerDim)
        self._linear2.wrappedValue = flux2PreQuantizedLinear(Flux3KleinDims.innerDim, Flux3KleinDims.innerDim)
        super.init()
    }

    /// The reference carries times in bfloat16, so the time and its embedding are rounded to it.
    func callAsFunction(_ timestep: Float) -> MLXArray {
        let scaled = MLXArray([timestep]).asType(.bfloat16) * 1000
        let embedding = Flux2TimestepGuidanceEmbeddings.sinusoidalEmbedding(
            scaled.asType(.float32), dim: Flux3KleinDims.timestepChannels)
        return linear2(silu(linear1(embedding.asType(.bfloat16))))
    }
}

final class Flux3Attention: Module {
    @ModuleInfo(key: "to_q") var toQ: QuantizedLinear
    @ModuleInfo(key: "to_k") var toK: QuantizedLinear
    @ModuleInfo(key: "to_v") var toV: QuantizedLinear
    @ModuleInfo(key: "to_out") var toOut: QuantizedLinear
    @ModuleInfo(key: "norm_q") var normQ: RMSNorm
    @ModuleInfo(key: "norm_k") var normK: RMSNorm

    override init() {
        let dim = Flux3KleinDims.innerDim
        self._toQ.wrappedValue = flux2PreQuantizedLinear(dim, dim)
        self._toK.wrappedValue = flux2PreQuantizedLinear(dim, dim)
        self._toV.wrappedValue = flux2PreQuantizedLinear(dim, dim)
        self._toOut.wrappedValue = flux2PreQuantizedLinear(dim, dim)
        self._normQ.wrappedValue = RMSNorm(dimensions: Flux3KleinDims.headDim, eps: Flux3KleinDims.normEps)
        self._normK.wrappedValue = RMSNorm(dimensions: Flux3KleinDims.headDim, eps: Flux3KleinDims.normEps)
        super.init()
    }

    func callAsFunction(_ x: MLXArray, rotary: Flux3Rotary) -> MLXArray {
        let batch = x.dim(0), length = x.dim(1)
        func heads(_ projected: MLXArray) -> MLXArray {
            projected.reshaped([batch, length, Flux3KleinDims.numHeads, Flux3KleinDims.headDim]).transposed(0, 2, 1, 3)
        }
        // Norm and rotation both in float32, then back to the stream's type.
        let (q, k) = Flux2PosEmbed.applyRoPE(
            q: normQ(heads(toQ(x)).asType(.float32)), k: normK(heads(toK(x)).asType(.float32)),
            cos: rotary.cos, sin: rotary.sin)
        let attended = MLXFast.scaledDotProductAttention(
            queries: q.asType(x.dtype), keys: k.asType(x.dtype), values: heads(toV(x)),
            scale: 1 / Float(Flux3KleinDims.headDim).squareRoot(), mask: nil)
        return toOut(attended.transposed(0, 2, 1, 3).reshaped([batch, length, Flux3KleinDims.innerDim]))
    }
}

/// Attention and feed-forward side by side on the same modulated input.
final class Flux3Block: Module {
    typealias Modulation = (shift: MLXArray, scale: MLXArray, gate: MLXArray)

    let norm = LayerNorm(dimensions: Flux3KleinDims.innerDim, eps: Flux3KleinDims.normEps, affine: false)
    @ModuleInfo(key: "attn") var attn: Flux3Attention
    @ModuleInfo(key: "ff") var ff: Flux2FeedForward

    override init() {
        self._attn.wrappedValue = Flux3Attention()
        self._ff.wrappedValue = Flux2FeedForward(dim: Flux3KleinDims.innerDim, mult: Flux3KleinDims.mlpRatio)
        super.init()
    }

    func callAsFunction(_ x: MLXArray, rotary: Flux3Rotary, modulation: Modulation) -> MLXArray {
        let modulated = (1 + modulation.scale) * norm(x) + modulation.shift
        return x + modulation.gate * (attn(modulated, rotary: rotary) + ff(modulated))
    }
}

/// Text-to-image half of the FLUX.3-Image-Klein transformer (the reference-image tensors are not loaded).
final class Flux3Transformer: Module {
    @ModuleInfo(key: "timestep_embedder") var timestepEmbedder: Flux3TimestepEmbedder
    @ModuleInfo(key: "target_timestep_embedder") var targetTimestepEmbedder: Flux3TimestepEmbedder
    @ModuleInfo(key: "early_image_modulation") var earlyImageModulation: Flux2Modulation
    @ModuleInfo(key: "early_text_modulation") var earlyTextModulation: Flux2Modulation
    @ModuleInfo(key: "single_image_modulation") var singleImageModulation: Flux2Modulation
    @ModuleInfo(key: "single_text_modulation") var singleTextModulation: Flux2Modulation
    @ModuleInfo(key: "x_embedder") var xEmbedder: QuantizedLinear
    @ModuleInfo(key: "context_embedder") var contextEmbedder: QuantizedLinear
    @ModuleInfo(key: "image_mode_blocks") var imageBlocks: [Flux3Block]
    @ModuleInfo(key: "txt_mode_blocks") var textBlocks: [Flux3Block]
    @ModuleInfo(key: "single_transformer_blocks") var singleBlocks: [Flux3Block]
    @ModuleInfo(key: "norm_out") var normOut: Flux2AdaLayerNormContinuous
    @ModuleInfo(key: "proj_out") var projOut: QuantizedLinear

    override init() {
        let dim = Flux3KleinDims.innerDim
        self._timestepEmbedder.wrappedValue = Flux3TimestepEmbedder()
        self._targetTimestepEmbedder.wrappedValue = Flux3TimestepEmbedder()
        self._earlyImageModulation.wrappedValue = Flux2Modulation(dim: dim, modParamSets: 1)
        self._earlyTextModulation.wrappedValue = Flux2Modulation(dim: dim, modParamSets: 1)
        self._singleImageModulation.wrappedValue = Flux2Modulation(dim: dim, modParamSets: 1)
        self._singleTextModulation.wrappedValue = Flux2Modulation(dim: dim, modParamSets: 1)
        self._xEmbedder.wrappedValue = flux2PreQuantizedLinear(Flux3KleinDims.inChannels, dim)
        self._contextEmbedder.wrappedValue = flux2PreQuantizedLinear(Qwen3PromptEncoding.flux3.embeddingWidth, dim)
        self._imageBlocks.wrappedValue = (0..<Flux3KleinDims.numModeLayers).map { _ in Flux3Block() }
        self._textBlocks.wrappedValue = (0..<Flux3KleinDims.numModeLayers).map { _ in Flux3Block() }
        self._singleBlocks.wrappedValue = (0..<Flux3KleinDims.numSingleLayers).map { _ in Flux3Block() }
        self._normOut.wrappedValue = Flux2AdaLayerNormContinuous(embeddingDim: dim)
        self._projOut.wrappedValue = flux2PreQuantizedLinear(dim, Flux3KleinDims.inChannels)
        super.init()
    }

    /// Rotary tables of one picture, the same for every step.
    struct Positions {
        let image: Flux3Rotary
        let text: Flux3Rotary
        let joint: Flux3Rotary

        init(rows: Int, columns: Int, textLength: Int) {
            let imageIDs = Flux3RoPE.imageIDs(height: rows, width: columns)
            let textIDs = Flux3RoPE.textIDs(count: textLength)
            image = Flux3Rotary(imageIDs)
            text = Flux3Rotary(textIDs)
            joint = Flux3Rotary(imageIDs + textIDs)
        }
    }

    /// Velocity that takes `latents` (`[1, tokens, 128]`) from `timestep` to `target` in one jump.
    func callAsFunction(
        _ latents: MLXArray, promptEmbeds: MLXArray, timestep: Float, target: Float, positions: Positions
    ) -> MLXArray {
        // Image tokens know the current time, text tokens stand at time 0, and both know the target.
        let targetEmbedding = targetTimestepEmbedder(target)
        let imageTime = timestepEmbedder(timestep) + targetEmbedding
        let textTime = timestepEmbedder(0) + targetEmbedding

        var image = xEmbedder(latents.asType(.bfloat16))
        var text = contextEmbedder(promptEmbeds.asType(.bfloat16))
        let imageCount = image.dim(1), textCount = text.dim(1)

        let earlyImage = earlyImageModulation(imageTime)[0]
        let earlyText = earlyTextModulation(textTime)[0]
        for index in 0..<Flux3KleinDims.numModeLayers {
            image = imageBlocks[index](image, rotary: positions.image, modulation: earlyImage)
            text = textBlocks[index](text, rotary: positions.text, modulation: earlyText)
        }

        // One stream from here on, still with each token's own modulation.
        let singleImage = singleImageModulation(imageTime)[0]
        let singleText = singleTextModulation(textTime)[0]
        func joined(_ part: KeyPath<Flux3Block.Modulation, MLXArray>) -> MLXArray {
            MLX.concatenated([
                MLX.broadcast(singleImage[keyPath: part], to: [1, imageCount, Flux3KleinDims.innerDim]),
                MLX.broadcast(singleText[keyPath: part], to: [1, textCount, Flux3KleinDims.innerDim]),
            ], axis: 1)
        }
        let modulation: Flux3Block.Modulation = (joined(\.shift), joined(\.scale), joined(\.gate))
        var joint = MLX.concatenated([image, text], axis: 1)
        for block in singleBlocks {
            joint = block(joint, rotary: positions.joint, modulation: modulation)
        }
        return projOut(normOut(joint[0..., 0..<imageCount, 0...], temb: imageTime))
    }

    static func load(from directory: URL) throws -> Flux3Transformer {
        let weights = try flux2LoadSafetensorsDirectory(at: directory) { Flux3WeightKeys.transformer($0) }
        let model = Flux3Transformer()
        try flux2ApplyFlatWeights(into: model, mapping: weights, component: "transformer")
        eval(model.parameters())
        return model
    }
}
