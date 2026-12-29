// SenseNova-U1.6-8B-MoT, text to image only. Adapted from https://github.com/xocialize/sensenova-u1-swift
// (MIT License, Copyright (c) 2026 Xocialize; full text in NOTICE), and checked against SenseTime's
// https://github.com/OpenSenseNova/SenseNova-U1 (Apache 2.0).
import Foundation

// MARK: - Architecture Constants

/// One 42-layer Qwen3 skeleton with two sets of weights: the "understanding" stream reads the prompt, and
/// the "generation" stream (`_mot_gen`) predicts the picture. There is no VAE: one token is 32 x 32 pixels.
public enum SenseNovaU16Dims {
    public static let hiddenSize = 4096
    public static let intermediateSize = 12_288
    public static let numLayers = 42
    public static let numHeads = 32
    public static let numKeyValueHeads = 8
    public static let headDim = 128
    public static let vocabSize = 151_936
    public static let rmsNormEps: Float = 1e-6
    /// Rotary positions: 64 of a head's 128 dimensions follow time, 32 the row and 32 the column.
    public static let timeRotaryDim = 64
    public static let gridRotaryDim = 32
    public static let timeRotaryTheta: Float = 5_000_000
    public static let gridRotaryTheta: Float = 10_000

    public static let patchSize = 16
    public static let patchEmbedDim = 1024
    public static let patchRotaryTheta: Float = 10_000
    /// Patches are merged 2 x 2 into a token.
    public static let mergeSize = 2
    public static let pixelsPerToken = patchSize * mergeSize
    public static let timestepFrequencies = 256
    public static let pixelHeadOutputs = 192

    public static let quantizationBits = 4
    public static let quantizationGroupSize = 64
}

// MARK: - Schedule

/// Rectified flow from noise (`t = 0`) to the picture (`t = 1`).
public enum SenseNovaU16Scheduler {
    /// What the reference's command line uses. `timestep_shift` in config.json (1) is a training value.
    public static let shift: Float = 3
    public static let noiseScaleBaseTokens: Float = 64
    public static let noiseScaleMax: Float = 16

    /// `steps + 1` times. The reference also clamps `1 - t` to 0.02, which 8 steps never reach.
    public static func timesteps(steps: Int) -> [Float] {
        let count = max(1, steps)
        return (0...count).map { step in
            let sigma = 1 - Float(step) / Float(count)
            return 1 - shift * sigma / (1 + (shift - 1) * sigma)
        }
    }

    /// Bigger pictures start from stronger noise: `sqrt(tokens / 64)`, at most 16.
    public static func noiseScale(tokens: Int) -> Float {
        min((Float(tokens) / noiseScaleBaseTokens).squareRoot(), noiseScaleMax)
    }
}

// MARK: - Canvas

/// The size the model draws at. Its sides are multiples of 32, while alo's are multiples of 16, so the
/// picture is drawn up to 16 pixels larger and the middle is kept.
public struct SenseNovaU16Canvas: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// Where the requested picture starts on the canvas.
    public let left: Int
    public let top: Int

    public init(width: Int, height: Int) {
        func roundedUp(_ side: Int) -> Int {
            let tile = SenseNovaU16Dims.pixelsPerToken
            return (max(1, side) + tile - 1) / tile * tile
        }
        self.width = roundedUp(width)
        self.height = roundedUp(height)
        left = (self.width - width) / 2
        top = (self.height - height) / 2
    }

    public var tokenRows: Int { height / SenseNovaU16Dims.pixelsPerToken }
    public var tokenColumns: Int { width / SenseNovaU16Dims.pixelsPerToken }
    public var tokenCount: Int { tokenRows * tokenColumns }
}

// MARK: - Prompt

/// The `neo1_0` chat template of a text-to-image request that skips the thinking phase.
public enum SenseNovaU16Prompt {
    public static let maxPromptTokens = 512

    /// Everything before the prompt. The system message is SenseTime's `SYSTEM_MESSAGE_FOR_GEN`, verbatim.
    public static let prefix = "<|im_start|>system\n" + systemMessage + "<|im_end|>\n<|im_start|>user\n"
    /// Everything after it. The picture's tokens follow `<img>`.
    public static let suffix = "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n<img>"

    /// Every special token starts with `<`, so without one a prompt cannot leave its place in the template.
    public static func clean(_ prompt: String) -> String {
        prompt.replacingOccurrences(of: "<", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let systemMessage = """
        You are an image generation and editing assistant that accurately understands and executes user intent.

        You support two modes:

        1. Think Mode:
        If the task requires reasoning, you MUST start with a <think></think> block. Put all reasoning inside the block using plain text. DO NOT include any image tags. Keep it reasonable and directly useful for producing the final image.

        2. Non-Think Mode:
        If no reasoning is needed, directly produce the final image.

        Task Types:

        A. Text-to-Image Generation:
        - Generate a high-quality image based on the user's description.
        - Ensure visual clarity, semantic consistency, and completeness.
        - DO NOT introduce elements that contradict or override the user's intent.

        B. Image Editing:
        - Use the provided image(s) as input or reference for modification or transformation.
        - The result can be an edited image or a new image based on the reference(s).
        - Preserve all unspecified attributes unless explicitly changed.

        General Rules:
        - For any visible text in the image, follow the language specified for the rendered text in the user's description, not the language of the prompt. If no language is specified, use the user's input language.
        """
}

// MARK: - Weights

/// Every tensor of `mlx-community/SenseNova-U1.6-8B-MoT-4step-4bit`, and which stage uses it.
public enum SenseNovaU16Weights {
    public enum Stage: Equatable, Sendable {
        case understanding
        case generation
    }

    public struct Tensor: Equatable, Sendable {
        /// Packed 4-bit weights are `uint32`; all others are `bfloat16`.
        public let isPacked: Bool
        public let shape: [Int]

        public init(isPacked: Bool = false, shape: [Int]) {
            self.isPacked = isPacked
            self.shape = shape
        }

        public var bytes: Int { shape.reduce(isPacked ? 4 : 2, *) }
    }

    /// The stage that reads `key`, and its name in that stage's module. Nil for what a picture from text
    /// never needs: the language head and the patch embedding for pictures the model looks at.
    public static func place(_ key: String) -> (stage: Stage, name: String)? {
        let model = "language_model.model."
        if key.hasPrefix("fm_modules.") {
            return (.generation, String(key.dropFirst("fm_modules.".count)))
        }
        guard key.hasPrefix(model) else { return nil }
        let name = String(key.dropFirst(model.count))
        if name.contains("_mot_gen") {
            return (.generation, name.replacingOccurrences(of: "_mot_gen", with: ""))
        }
        // The prompt is only read as keys and values, which come before the final norm.
        return name == "norm.weight" ? nil : (.understanding, name)
    }

    public static let expected: [String: Tensor] = {
        typealias Dims = SenseNovaU16Dims
        var tensors: [String: Tensor] = [:]

        func quantized(_ name: String, _ input: Int, _ output: Int) {
            let groups = [output, input / Dims.quantizationGroupSize]
            tensors[name + ".weight"] = Tensor(isPacked: true, shape: [output, input * Dims.quantizationBits / 32])
            tensors[name + ".scales"] = Tensor(shape: groups)
            tensors[name + ".biases"] = Tensor(shape: groups)
        }
        func biased(_ name: String, _ shape: [Int]) {
            tensors[name + ".weight"] = Tensor(shape: shape)
            tensors[name + ".bias"] = Tensor(shape: [shape[0]])
        }

        let (hidden, patch) = (Dims.hiddenSize, Dims.patchEmbedDim)
        let keyValueSize = Dims.numKeyValueHeads * Dims.headDim
        for index in 0..<Dims.numLayers {
            let layer = "language_model.model.layers.\(index)."
            for stream in ["", "_mot_gen"] {
                for (name, output) in [("q_proj", hidden), ("k_proj", keyValueSize), ("v_proj", keyValueSize), ("o_proj", hidden)] {
                    quantized("\(layer)self_attn.\(name)\(stream)", hidden, output)
                }
                for name in ["q_norm", "k_norm", "q_norm_hw", "k_norm_hw"] {
                    tensors["\(layer)self_attn.\(name)\(stream).weight"] = Tensor(shape: [Dims.headDim / 2])
                }
                quantized("\(layer)mlp\(stream).gate_proj", hidden, Dims.intermediateSize)
                quantized("\(layer)mlp\(stream).up_proj", hidden, Dims.intermediateSize)
                quantized("\(layer)mlp\(stream).down_proj", Dims.intermediateSize, hidden)
                tensors["\(layer)input_layernorm\(stream).weight"] = Tensor(shape: [hidden])
                tensors["\(layer)post_attention_layernorm\(stream).weight"] = Tensor(shape: [hidden])
            }
        }
        tensors["language_model.model.norm.weight"] = Tensor(shape: [hidden])
        tensors["language_model.model.norm_mot_gen.weight"] = Tensor(shape: [hidden])
        tensors["language_model.model.embed_tokens.weight"] = Tensor(shape: [Dims.vocabSize, hidden])
        tensors["language_model.lm_head.weight"] = Tensor(shape: [Dims.vocabSize, hidden])

        // Convolution weights are (out, height, width, in).
        for model in ["vision_model", "fm_modules.vision_model_mot_gen"] {
            biased("\(model).embeddings.patch_embedding", [patch, Dims.patchSize, Dims.patchSize, 3])
            biased("\(model).embeddings.dense_embedding", [hidden, Dims.mergeSize, Dims.mergeSize, patch])
        }
        for embedder in ["timestep_embedder", "noise_scale_embedder"] {
            biased("fm_modules.\(embedder).mlp.0", [hidden, Dims.timestepFrequencies])
            biased("fm_modules.\(embedder).mlp.1", [hidden, hidden])
        }
        biased("fm_modules.fm_head.conv1", [hidden / 4, 3, 3, hidden / 4])
        biased("fm_modules.fm_head.conv2", [Dims.pixelHeadOutputs, 3, 3, hidden / 16])
        return tensors
    }()

    /// What differs between `found` and the files this code was written for; empty when nothing does.
    public static func problems(in found: [String: Tensor]) -> [String] {
        let missing = expected.keys.filter { found[$0] == nil }.map { "missing \($0)" }
        let wrong = found.compactMap { key, tensor -> String? in
            guard let wanted = expected[key] else { return "unexpected \(key)" }
            return tensor == wanted ? nil : "\(key) is \(tensor.shape), not \(wanted.shape)"
        }
        return (missing + wrong).sorted()
    }
}

/// `config.json` has to describe the network above, or the weights would load and draw noise.
public enum SenseNovaU16Config {
    private static let expected: [(path: [String], value: Double)] = {
        typealias Dims = SenseNovaU16Dims
        return [
            (["patch_size"], Double(Dims.patchSize)),
            (["downsample_ratio"], 1 / Double(Dims.mergeSize)),
            (["add_noise_scale_embedding"], 1),
            (["use_pixel_head"], 1),
            (["noise_scale"], 1),
            (["noise_scale_base_image_seq_len"], Double(SenseNovaU16Scheduler.noiseScaleBaseTokens)),
            (["noise_scale_max_value"], Double(SenseNovaU16Scheduler.noiseScaleMax)),
            (["quantization", "bits"], Double(Dims.quantizationBits)),
            (["quantization", "group_size"], Double(Dims.quantizationGroupSize)),
            (["llm_config", "hidden_size"], Double(Dims.hiddenSize)),
            (["llm_config", "intermediate_size"], Double(Dims.intermediateSize)),
            (["llm_config", "num_hidden_layers"], Double(Dims.numLayers)),
            (["llm_config", "num_attention_heads"], Double(Dims.numHeads)),
            (["llm_config", "num_key_value_heads"], Double(Dims.numKeyValueHeads)),
            (["llm_config", "head_dim"], Double(Dims.headDim)),
            (["llm_config", "vocab_size"], Double(Dims.vocabSize)),
            (["llm_config", "rms_norm_eps"], Double(Dims.rmsNormEps)),
            (["llm_config", "rope_theta"], Double(Dims.timeRotaryTheta)),
            (["llm_config", "rope_theta_hw"], Double(Dims.gridRotaryTheta)),
            (["vision_config", "hidden_size"], Double(Dims.patchEmbedDim)),
            (["vision_config", "rope_theta_vision"], Double(Dims.patchRotaryTheta)),
        ]
    }()

    /// The names of the values that are missing or different.
    public static func problems(in data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ["config.json is not a JSON object"]
        }
        return expected.compactMap { path, wanted in
            let value = path.reduce(root as Any?) { ($0 as? [String: Any])?[$1] }
            if let number = (value as? NSNumber)?.doubleValue, abs(number - wanted) <= abs(wanted) * 1e-6 { return nil }
            return path.joined(separator: ".")
        }
    }
}
