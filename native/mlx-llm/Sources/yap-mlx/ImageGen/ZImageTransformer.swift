import Foundation
import MLX
import MLXNN
import YapMLXCore

/// Self-attention of Z-Image: 30 heads, QK-RMSNorm, three-axis RoPE, no biases.
final class ZImageAttention: Module {
    @ModuleInfo(key: "to_q") var toQ: QuantizedLinear
    @ModuleInfo(key: "to_k") var toK: QuantizedLinear
    @ModuleInfo(key: "to_v") var toV: QuantizedLinear
    @ModuleInfo(key: "to_out") var toOut: QuantizedLinear
    @ModuleInfo(key: "norm_q") var normQ: RMSNorm
    @ModuleInfo(key: "norm_k") var normK: RMSNorm

    override init() {
        let dim = ZImageDims.dim
        self._toQ.wrappedValue = flux2PreQuantizedLinear(dim, dim)
        self._toK.wrappedValue = flux2PreQuantizedLinear(dim, dim)
        self._toV.wrappedValue = flux2PreQuantizedLinear(dim, dim)
        self._toOut.wrappedValue = flux2PreQuantizedLinear(dim, dim)
        self._normQ.wrappedValue = RMSNorm(dimensions: ZImageDims.headDim, eps: ZImageDims.normEps)
        self._normK.wrappedValue = RMSNorm(dimensions: ZImageDims.headDim, eps: ZImageDims.normEps)
        super.init()
    }

    func callAsFunction(_ x: MLXArray, rope: ZImageRoPE) -> MLXArray {
        let batch = x.dim(0), length = x.dim(1)
        func heads(_ projected: MLXArray) -> MLXArray {
            projected.reshaped([batch, length, ZImageDims.numHeads, ZImageDims.headDim]).transposed(0, 2, 1, 3)
        }
        let (q, k) = Flux2PosEmbed.applyRoPE(
            q: normQ(heads(toQ(x))), k: normK(heads(toK(x))), cos: rope.cos, sin: rope.sin)
        let attended = MLXFast.scaledDotProductAttention(
            queries: q, keys: k, values: heads(toV(x)), scale: 1 / Float(ZImageDims.headDim).squareRoot(), mask: nil)
        return toOut(attended.transposed(0, 2, 1, 3).reshaped([batch, length, ZImageDims.dim]))
    }
}

/// SwiGLU: `w2(silu(w1(x)) * w3(x))`.
final class ZImageFeedForward: Module {
    @ModuleInfo(key: "w1") var w1: QuantizedLinear
    @ModuleInfo(key: "w2") var w2: QuantizedLinear
    @ModuleInfo(key: "w3") var w3: QuantizedLinear

    override init() {
        self._w1.wrappedValue = flux2PreQuantizedLinear(ZImageDims.dim, ZImageDims.feedForwardDim)
        self._w2.wrappedValue = flux2PreQuantizedLinear(ZImageDims.feedForwardDim, ZImageDims.dim)
        self._w3.wrappedValue = flux2PreQuantizedLinear(ZImageDims.dim, ZImageDims.feedForwardDim)
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        w2(silu(w1(x)) * w3(x))
    }
}

/// Attention and feed-forward, each between two norms. Blocks that see the image are also modulated by
/// the time; the two that refine the caption are not.
final class ZImageBlock: Module {
    @ModuleInfo(key: "attention") var attention: ZImageAttention
    @ModuleInfo(key: "feed_forward") var feedForward: ZImageFeedForward
    @ModuleInfo(key: "attention_norm1") var attentionNorm1: RMSNorm
    @ModuleInfo(key: "attention_norm2") var attentionNorm2: RMSNorm
    @ModuleInfo(key: "ffn_norm1") var ffnNorm1: RMSNorm
    @ModuleInfo(key: "ffn_norm2") var ffnNorm2: RMSNorm
    @ModuleInfo(key: "adaLN_modulation") var modulation: QuantizedLinear?

    init(modulated: Bool) {
        self._attention.wrappedValue = ZImageAttention()
        self._feedForward.wrappedValue = ZImageFeedForward()
        self._attentionNorm1.wrappedValue = RMSNorm(dimensions: ZImageDims.dim, eps: ZImageDims.normEps)
        self._attentionNorm2.wrappedValue = RMSNorm(dimensions: ZImageDims.dim, eps: ZImageDims.normEps)
        self._ffnNorm1.wrappedValue = RMSNorm(dimensions: ZImageDims.dim, eps: ZImageDims.normEps)
        self._ffnNorm2.wrappedValue = RMSNorm(dimensions: ZImageDims.dim, eps: ZImageDims.normEps)
        self._modulation.wrappedValue = modulated
            ? flux2PreQuantizedLinear(ZImageDims.timestepDim, 4 * ZImageDims.dim, bias: true) : nil
        super.init()
    }

    func callAsFunction(_ x: MLXArray, rope: ZImageRoPE, time: MLXArray? = nil) -> MLXArray {
        guard let modulation, let time else {
            let h = x + attentionNorm2(attention(attentionNorm1(x), rope: rope))
            return h + ffnNorm2(feedForward(ffnNorm1(h)))
        }
        // Scale and gate for the attention, then for the feed-forward.
        let parts = MLX.split(modulation(time).expandedDimensions(axis: 1), parts: 4, axis: 2)
        let h = x + tanh(parts[1]) * attentionNorm2(attention(attentionNorm1(x) * (1 + parts[0]), rope: rope))
        return h + tanh(parts[3]) * ffnNorm2(feedForward(ffnNorm1(h) * (1 + parts[2])))
    }
}

final class ZImageTimestepEmbedder: Module {
    @ModuleInfo(key: "linear1") var linear1: QuantizedLinear
    @ModuleInfo(key: "linear2") var linear2: QuantizedLinear

    override init() {
        self._linear1.wrappedValue = flux2PreQuantizedLinear(
            ZImageDims.timestepFrequencies, ZImageDims.timestepHiddenDim, bias: true)
        self._linear2.wrappedValue = flux2PreQuantizedLinear(
            ZImageDims.timestepHiddenDim, ZImageDims.timestepDim, bias: true)
        super.init()
    }

    func callAsFunction(_ timestep: Float) -> MLXArray {
        let embedding = Flux2TimestepGuidanceEmbeddings.sinusoidalEmbedding(
            MLXArray([timestep * ZImageDims.timestepScale]), dim: ZImageDims.timestepFrequencies)
        // Computed in float32; cast here, or the modulation would promote every block to float32.
        return linear2(silu(linear1(embedding))).asType(.bfloat16)
    }
}

final class ZImageFinalLayer: Module {
    @ModuleInfo(key: "linear") var linear: QuantizedLinear
    @ModuleInfo(key: "adaLN_modulation") var modulation: QuantizedLinear
    let norm = LayerNorm(dimensions: ZImageDims.dim, eps: ZImageDims.finalNormEps, affine: false)

    override init() {
        self._linear.wrappedValue = flux2PreQuantizedLinear(ZImageDims.dim, ZImageDims.patchDim, bias: true)
        self._modulation.wrappedValue = flux2PreQuantizedLinear(ZImageDims.timestepDim, ZImageDims.dim, bias: true)
        super.init()
    }

    func callAsFunction(_ x: MLXArray, time: MLXArray) -> MLXArray {
        linear(norm(x) * (1 + modulation(silu(time))).expandedDimensions(axis: 1))
    }
}

struct ZImageRoPE {
    let cos: MLXArray
    let sin: MLXArray

    /// `ids` holds one `(sequence, row, column)` per token.
    init(_ ids: [[Int32]]) {
        let embed = Flux2PosEmbed(theta: ZImageDims.ropeTheta, axesDim: ZImageDims.ropeAxes)
        (cos, sin) = embed(MLXArray(ids.flatMap { $0 }, [ids.count, 3]))
    }

    private init(cos: MLXArray, sin: MLXArray) {
        self.cos = cos
        self.sin = sin
    }

    func followed(by other: ZImageRoPE) -> ZImageRoPE {
        ZImageRoPE(
            cos: MLX.concatenated([cos, other.cos], axis: 0), sin: MLX.concatenated([sin, other.sin], axis: 0))
    }
}

/// The single-stream transformer: image and caption are refined on their own, then run together.
final class ZImageTransformer: Module {
    @ModuleInfo(key: "x_embedder") var xEmbedder: QuantizedLinear
    @ModuleInfo(key: "t_embedder") var tEmbedder: ZImageTimestepEmbedder
    @ModuleInfo(key: "cap_norm") var capNorm: RMSNorm
    @ModuleInfo(key: "cap_proj") var capProj: QuantizedLinear
    @ParameterInfo(key: "x_pad_token") var xPadToken: MLXArray
    @ParameterInfo(key: "cap_pad_token") var capPadToken: MLXArray
    @ModuleInfo(key: "noise_refiner") var noiseRefiner: [ZImageBlock]
    @ModuleInfo(key: "context_refiner") var contextRefiner: [ZImageBlock]
    @ModuleInfo(key: "layers") var layers: [ZImageBlock]
    @ModuleInfo(key: "final_layer") var finalLayer: ZImageFinalLayer

    override init() {
        let dim = ZImageDims.dim
        self._xEmbedder.wrappedValue = flux2PreQuantizedLinear(ZImageDims.patchDim, dim, bias: true)
        self._tEmbedder.wrappedValue = ZImageTimestepEmbedder()
        self._capNorm.wrappedValue = RMSNorm(dimensions: ZImageDims.captionDim, eps: ZImageDims.normEps)
        self._capProj.wrappedValue = flux2PreQuantizedLinear(ZImageDims.captionDim, dim, bias: true)
        self._xPadToken.wrappedValue = MLXArray.zeros([1, dim], dtype: .bfloat16)
        self._capPadToken.wrappedValue = MLXArray.zeros([1, dim], dtype: .bfloat16)
        self._noiseRefiner.wrappedValue = (0..<ZImageDims.numRefinerLayers).map { _ in ZImageBlock(modulated: true) }
        self._contextRefiner.wrappedValue = (0..<ZImageDims.numRefinerLayers).map { _ in ZImageBlock(modulated: false) }
        self._layers.wrappedValue = (0..<ZImageDims.numLayers).map { _ in ZImageBlock(modulated: true) }
        self._finalLayer.wrappedValue = ZImageFinalLayer()
        super.init()
    }

    /// What stays the same for every step of one picture: the refined caption and the positions.
    struct Conditioning {
        let caption: MLXArray
        let imageRoPE: ZImageRoPE
        let jointRoPE: ZImageRoPE
        let rows: Int
        let columns: Int
        let imagePadding: Int
    }

    /// `captionFeatures` is `[1, tokens, 2560]`; `rows` and `columns` count 2 x 2 patches.
    func condition(captionFeatures: MLXArray, rows: Int, columns: Int) -> Conditioning {
        let captionPadding = Self.padding(captionFeatures.dim(1))
        let captionLength = captionFeatures.dim(1) + captionPadding
        let captionRoPE = ZImageRoPE((0..<captionLength).map { [Int32($0 + 1), 0, 0] })

        // The image comes right after the caption in the sequence axis; its padding sits at the origin.
        let imagePadding = Self.padding(rows * columns)
        var imageIDs = (0..<rows * columns).map {
            [Int32(captionLength + 1), Int32($0 / columns), Int32($0 % columns)]
        }
        imageIDs += Array(repeating: [0, 0, 0], count: imagePadding)
        let imageRoPE = ZImageRoPE(imageIDs)

        var caption = Self.pad(capProj(capNorm(captionFeatures)), by: captionPadding, with: capPadToken)
        for block in contextRefiner {
            caption = block(caption, rope: captionRoPE)
        }
        let joint = imageRoPE.followed(by: captionRoPE)
        eval(caption, imageRoPE.cos, imageRoPE.sin, joint.cos, joint.sin)
        return Conditioning(
            caption: caption, imageRoPE: imageRoPE, jointRoPE: joint, rows: rows, columns: columns,
            imagePadding: imagePadding)
    }

    /// Predicts the noise in `latents` (`[16, H, W]`) at `timestep` (`1 - sigma`).
    func callAsFunction(_ latents: MLXArray, timestep: Float, conditioning: Conditioning) -> MLXArray {
        let (rows, columns) = (conditioning.rows, conditioning.columns)
        let (channels, patch) = (ZImageDims.latentChannels, ZImageDims.patchSize)
        let time = tEmbedder(timestep)

        // [C, H, W] -> [1, patches, 2 * 2 * C]
        let patches = latents
            .reshaped([channels, rows, patch, columns, patch])
            .transposed(1, 3, 2, 4, 0)
            .reshaped([1, rows * columns, ZImageDims.patchDim])
        var image = Self.pad(xEmbedder(patches), by: conditioning.imagePadding, with: xPadToken)
        for block in noiseRefiner {
            image = block(image, rope: conditioning.imageRoPE, time: time)
        }

        var joint = MLX.concatenated([image, conditioning.caption], axis: 1)
        for block in layers {
            joint = block(joint, rope: conditioning.jointRoPE, time: time)
        }

        let output = finalLayer(joint[0..., 0..<(rows * columns), 0...], time: time)
        return -output
            .reshaped([rows, columns, patch, patch, channels])
            .transposed(4, 0, 2, 1, 3)
            .reshaped([channels, rows * patch, columns * patch])
    }

    private static func padding(_ count: Int) -> Int {
        (ZImageDims.sequenceMultiple - count % ZImageDims.sequenceMultiple) % ZImageDims.sequenceMultiple
    }

    /// No mask goes with the padding: the learned tokens attend and are attended to, as in the reference.
    private static func pad(_ x: MLXArray, by count: Int, with token: MLXArray) -> MLXArray {
        guard count > 0 else { return x }
        return MLX.concatenated([x, MLX.broadcast(token, to: [1, count, ZImageDims.dim]).asType(x.dtype)], axis: 1)
    }

    static func load(from directory: URL) throws -> ZImageTransformer {
        let weights = try flux2LoadSafetensorsDirectory(at: directory) { ZImageWeightKeys.transformer($0) }
        let model = ZImageTransformer()
        try flux2ApplyFlatWeights(into: model, mapping: weights, component: "transformer")
        eval(model.parameters())
        return model
    }
}
