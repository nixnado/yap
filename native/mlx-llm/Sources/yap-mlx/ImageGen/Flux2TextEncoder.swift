import Foundation
import MLX
import MLXNN
import Tokenizers
import YapMLXCore

// MARK: - Qwen3 Tokenizer Wrapper

/// The Qwen3 tokenizer every image model shares. `Qwen3PromptEncoding.frame` adds the chat template.
struct Flux2Qwen3Tokenizer {
    private let tokenizer: any Tokenizers.Tokenizer

    static func load(from directory: URL) async throws -> Flux2Qwen3Tokenizer {
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("tokenizer.json").path) else {
            throw ImageModelError.missingFile(directory.appendingPathComponent("tokenizer.json").path)
        }
        do {
            let upstream = try await AutoTokenizer.from(modelFolder: directory)
            return Flux2Qwen3Tokenizer(tokenizer: upstream)
        } catch {
            throw ImageModelError.tokenizerLoadFailed("\(directory.path): \(error)")
        }
    }

    func encode(_ prompt: String) -> [Int32] {
        // Strip any raw special-token markers from user text so chat framing cannot be broken.
        let cleanPrompt = prompt
            .replacingOccurrences(of: "<|im_start|>", with: "")
            .replacingOccurrences(of: "<|im_end|>", with: "")
            .replacingOccurrences(of: "<|endoftext|>", with: "")
        return encodeTemplate(cleanPrompt)
    }

    /// Text of alo's own, in which special tokens count as such.
    func encodeTemplate(_ text: String) -> [Int32] {
        tokenizer.encode(text: text, addSpecialTokens: false).map { Int32($0) }
    }
}

// MARK: - Qwen3-4B 4-Bit Text Encoder

/// Exact match to `mflux`'s `Qwen3VLRMSNorm` (float32 variance & rsqrt, cast back to input dtype).
final class Qwen3TextRMSNorm: Module {
    @ParameterInfo(key: "weight") var weight: MLXArray
    let eps: Float

    init(dimensions: Int, eps: Float = Flux2TextEncoderDims.rmsNormEps) {
        self._weight.wrappedValue = MLXArray.ones([dimensions], dtype: .bfloat16)
        self.eps = eps
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        let inputDType = x.dtype
        let xF32 = x.asType(.float32)
        let variance = MLX.mean(xF32 * xF32, axis: -1, keepDims: true)
        let normed = xF32 * MLX.rsqrt(variance + eps)
        return (weight.asType(.float32) * normed).asType(inputDType)
    }
}

/// Rotary position embeddings for Qwen3-4B (`headDim = 128`).
final class Qwen3TextRotaryEmbedding: Module {
    @ParameterInfo(key: "inv_freq") var invFreq: MLXArray

    init(dim: Int = Flux2TextEncoderDims.headDim, base: Float) {
        let arange = MLXArray(stride(from: 0, to: dim, by: 2).map { Float($0) })
        let exponent = arange / Float(dim)
        self._invFreq.wrappedValue = 1.0 / MLX.pow(MLXArray(base), exponent)
        super.init()
    }

    func callAsFunction(positionIDs: MLXArray, dtype: DType) -> (cos: MLXArray, sin: MLXArray) {
        let inv = invFreq.asType(.float32).reshaped([1, 1, invFreq.dim(0)])
        let pos = positionIDs.asType(.float32).expandedDimensions(axis: -1)   // [B, S, 1]
        let freqs = pos * inv                                                 // [B, S, 64]
        let emb = MLX.concatenated([freqs, freqs], axis: -1)                  // [B, S, 128]
        return (MLX.cos(emb).asType(dtype), MLX.sin(emb).asType(dtype))
    }
}

/// Grouped-query self-attention for Qwen3-4B (32 Q heads, 8 KV heads, QK-RMSNorm, split-half RoPE).
final class Qwen3TextAttention: Module {
    @ModuleInfo(key: "q_proj") var qProj: QuantizedLinear
    @ModuleInfo(key: "k_proj") var kProj: QuantizedLinear
    @ModuleInfo(key: "v_proj") var vProj: QuantizedLinear
    @ModuleInfo(key: "o_proj") var oProj: QuantizedLinear
    @ModuleInfo(key: "q_norm") var qNorm: Qwen3TextRMSNorm
    @ModuleInfo(key: "k_norm") var kNorm: Qwen3TextRMSNorm

    let numHeads: Int
    let numKVHeads: Int
    let headDim: Int
    let numKVGroups: Int
    let scale: Float

    init(
        hiddenSize: Int = Flux2TextEncoderDims.hiddenSize,
        numHeads: Int = Flux2TextEncoderDims.numAttentionHeads,
        numKVHeads: Int = Flux2TextEncoderDims.numKeyValueHeads,
        headDim: Int = Flux2TextEncoderDims.headDim,
        qkNormEps: Float
    ) {
        self.numHeads = numHeads
        self.numKVHeads = numKVHeads
        self.headDim = headDim
        self.numKVGroups = numHeads / numKVHeads
        self.scale = 1.0 / Float(headDim).squareRoot()

        self._qProj.wrappedValue = flux2PreQuantizedLinear(hiddenSize, numHeads * headDim, bias: false)
        self._kProj.wrappedValue = flux2PreQuantizedLinear(hiddenSize, numKVHeads * headDim, bias: false)
        self._vProj.wrappedValue = flux2PreQuantizedLinear(hiddenSize, numKVHeads * headDim, bias: false)
        self._oProj.wrappedValue = flux2PreQuantizedLinear(numHeads * headDim, hiddenSize, bias: false)
        self._qNorm.wrappedValue = Qwen3TextRMSNorm(dimensions: headDim, eps: qkNormEps)
        self._kNorm.wrappedValue = Qwen3TextRMSNorm(dimensions: headDim, eps: qkNormEps)
        super.init()
    }

    func callAsFunction(
        _ hiddenStates: MLXArray,
        attentionMask: MLXArray,
        cos: MLXArray,
        sin: MLXArray
    ) -> MLXArray {
        let bsz = hiddenStates.dim(0)
        let seqLen = hiddenStates.dim(1)
        let streamDType = hiddenStates.dtype

        var q = qProj(hiddenStates).reshaped([bsz, seqLen, numHeads, headDim])
        var k = kProj(hiddenStates).reshaped([bsz, seqLen, numKVHeads, headDim])
        var v = vProj(hiddenStates).reshaped([bsz, seqLen, numKVHeads, headDim])

        q = qNorm(q).transposed(0, 2, 1, 3)   // [B, Hq, S, D]
        k = kNorm(k).transposed(0, 2, 1, 3)   // [B, Hkv, S, D]
        v = v.transposed(0, 2, 1, 3)

        let cosE = cos.expandedDimensions(axis: 1)   // [B, 1, S, D]
        let sinE = sin.expandedDimensions(axis: 1)
        q = (q * cosE) + (Self.rotateHalf(q) * sinE)
        k = (k * cosE) + (Self.rotateHalf(k) * sinE)

        // Expand KV heads 8 -> 32 (matches mflux's `_repeat_kv` before float32 SDPA).
        if numKVGroups > 1 {
            k = Self.repeatKV(k, groups: numKVGroups)
            v = Self.repeatKV(v, groups: numKVGroups)
        }

        let attn = MLXFast.scaledDotProductAttention(
            queries: q.asType(.float32),
            keys: k.asType(.float32),
            values: v.asType(.float32),
            scale: scale,
            mask: .array(attentionMask.asType(.float32))
        ).asType(streamDType)

        let merged = attn.transposed(0, 2, 1, 3).reshaped([bsz, seqLen, numHeads * headDim])
        return oProj(merged)
    }

    private static func rotateHalf(_ x: MLXArray) -> MLXArray {
        let half = x.dim(-1) / 2
        let x1 = x[.ellipsis, 0..<half]
        let x2 = x[.ellipsis, half...]
        return MLX.concatenated([-x2, x1], axis: -1)
    }

    private static func repeatKV(_ x: MLXArray, groups: Int) -> MLXArray {
        let b = x.dim(0), h = x.dim(1), s = x.dim(2), d = x.dim(3)
        let expanded = x.expandedDimensions(axis: 2)
        let repeated = MLX.broadcast(expanded, to: [b, h, groups, s, d])
        return repeated.reshaped([b, h * groups, s, d])
    }
}

final class Qwen3TextMLP: Module {
    @ModuleInfo(key: "gate_proj") var gateProj: QuantizedLinear
    @ModuleInfo(key: "up_proj") var upProj: QuantizedLinear
    @ModuleInfo(key: "down_proj") var downProj: QuantizedLinear

    init(
        hiddenSize: Int = Flux2TextEncoderDims.hiddenSize,
        intermediateSize: Int = Flux2TextEncoderDims.intermediateSize
    ) {
        self._gateProj.wrappedValue = flux2PreQuantizedLinear(hiddenSize, intermediateSize, bias: false)
        self._upProj.wrappedValue = flux2PreQuantizedLinear(hiddenSize, intermediateSize, bias: false)
        self._downProj.wrappedValue = flux2PreQuantizedLinear(intermediateSize, hiddenSize, bias: false)
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        downProj(silu(gateProj(x)) * upProj(x))
    }
}

final class Qwen3TextDecoderLayer: Module {
    @ModuleInfo(key: "input_layernorm") var inputLayerNorm: Qwen3TextRMSNorm
    @ModuleInfo(key: "self_attn") var selfAttn: Qwen3TextAttention
    @ModuleInfo(key: "post_attention_layernorm") var postAttentionLayerNorm: Qwen3TextRMSNorm
    @ModuleInfo(key: "mlp") var mlp: Qwen3TextMLP

    init(qkNormEps: Float) {
        self._inputLayerNorm.wrappedValue = Qwen3TextRMSNorm(dimensions: Flux2TextEncoderDims.hiddenSize)
        self._selfAttn.wrappedValue = Qwen3TextAttention(qkNormEps: qkNormEps)
        self._postAttentionLayerNorm.wrappedValue = Qwen3TextRMSNorm(dimensions: Flux2TextEncoderDims.hiddenSize)
        self._mlp.wrappedValue = Qwen3TextMLP()
        super.init()
    }

    func callAsFunction(
        _ hiddenStates: MLXArray,
        attentionMask: MLXArray,
        cos: MLXArray,
        sin: MLXArray
    ) -> MLXArray {
        let residual1 = hiddenStates
        let attnOut = selfAttn(inputLayerNorm(hiddenStates), attentionMask: attentionMask, cos: cos, sin: sin)
        let h = residual1 + attnOut
        let residual2 = h
        let mlpOut = mlp(postAttentionLayerNorm(h))
        return residual2 + mlpOut
    }
}

/// Qwen3-4B 4-bit text encoder, cut off after the last layer the image model reads.
final class Flux2Qwen3TextEncoder: Module {
    let encoding: Qwen3PromptEncoding
    @ModuleInfo(key: "embed_tokens") var embedTokens: Flux2QuantizedEmbedding
    @ModuleInfo(key: "layers") var layers: [Qwen3TextDecoderLayer]
    @ModuleInfo(key: "rotary_emb") var rotaryEmb: Qwen3TextRotaryEmbedding

    init(encoding: Qwen3PromptEncoding) {
        self.encoding = encoding
        self._embedTokens.wrappedValue = Flux2QuantizedEmbedding(
            embeddingCount: Flux2TextEncoderDims.vocabSize,
            dimensions: Flux2TextEncoderDims.hiddenSize)
        self._layers.wrappedValue = (0..<encoding.activeLayerCount).map { _ in
            Qwen3TextDecoderLayer(qkNormEps: encoding.qkNormEps)
        }
        self._rotaryEmb.wrappedValue = Qwen3TextRotaryEmbedding(base: encoding.ropeTheta)
        super.init()
    }

    /// Concatenates the hidden states the model asks for into `[1, S, states * 2560]` (BF16).
    func promptEmbeds(for tokens: Qwen3PromptEncoding.Tokens) -> MLXArray {
        let seqLen = tokens.ids.count
        let maskDType: DType = .float32
        let negInf = MLXArray(-Float.infinity, dtype: maskDType)
        let zero = MLXArray(Float(0), dtype: maskDType)

        var hiddenStates = embedTokens(MLXArray(tokens.ids, [1, seqLen]))
            .asType(encoding.computesInFloat32 ? .float32 : .bfloat16)

        // 4D additive causal + padding mask: 0.0 for valid causal positions, -inf elsewhere.
        let paddingMask = MLX.where(MLXArray(tokens.mask, [1, 1, 1, seqLen]) .== Int32(1), zero, negInf)
        let idx = MLXArray(0..<Int32(seqLen))
        let causalMask = MLX.where(
            idx.expandedDimensions(axis: 0) .> idx.expandedDimensions(axis: 1), negInf, zero)
        let attentionMask = causalMask.reshaped([1, 1, seqLen, seqLen]) + paddingMask

        let (cos, sin) = rotaryEmb(positionIDs: MLXArray(tokens.positions, [1, seqLen]), dtype: hiddenStates.dtype)

        // Index 0 = embedding output; index `k` = output after `layers[k - 1]`.
        var captured: [Int: MLXArray] = [0: hiddenStates]
        for (layerIdx, layer) in layers.enumerated() {
            hiddenStates = layer(hiddenStates, attentionMask: attentionMask, cos: cos, sin: sin)
            let stateIndex = layerIdx + 1
            if encoding.hiddenStateIndices.contains(stateIndex) {
                captured[stateIndex] = hiddenStates
            }
            // Periodically materialize every 9 layers to keep intermediate graph memory low.
            if stateIndex % 9 == 0 {
                eval(hiddenStates)
            }
        }
        return MLX.concatenated(encoding.hiddenStateIndices.map { captured[$0]! }, axis: -1).asType(.bfloat16)
    }

    /// Loads the weights from `text_encoder/` without the layers after the last one read and without the
    /// final `norm.weight`.
    static func load(from directory: URL, encoding: Qwen3PromptEncoding) throws -> Flux2Qwen3TextEncoder {
        let weights = try flux2LoadSafetensorsDirectory(at: directory) { key in
            if key == "norm.weight" { return nil }
            let parts = key.split(separator: ".")
            if parts.first == "layers", let index = Int(parts[1]), index >= encoding.activeLayerCount { return nil }
            return key
        }
        let encoder = Flux2Qwen3TextEncoder(encoding: encoding)
        try flux2ApplyFlatWeights(into: encoder, mapping: weights, component: "text_encoder")
        eval(encoder.parameters())
        return encoder
    }
}
