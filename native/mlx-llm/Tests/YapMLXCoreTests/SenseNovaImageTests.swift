import Foundation
import Testing
@testable import YapMLXCore

@Test func senseNovaScheduleIsTheReferencesShiftOfThree() {
    let four = SenseNovaU16Scheduler.timesteps(steps: 4)
    #expect(four.count == 5)
    for (value, wanted) in zip(four, [0, 0.1, 0.25, 0.5, 1] as [Float]) { #expect(abs(value - wanted) < 1e-6) }
    #expect(SenseNovaU16Scheduler.timesteps(steps: 1) == [0, 1])
    // The last step divides by `1 - t`, so it must stay clear of the reference's clamp at 0.02.
    for steps in Flux2ImageDefaults.minSteps...Flux2ImageDefaults.maxSteps {
        let times = SenseNovaU16Scheduler.timesteps(steps: steps)
        #expect(times.first == 0 && times.last == 1)
        #expect(zip(times, times.dropFirst()).allSatisfy { $0 < $1 })
        #expect(1 - times[steps - 1] > 0.02)
    }
}

@Test func senseNovaNoiseGrowsWithThePicture() {
    #expect(SenseNovaU16Scheduler.noiseScale(tokens: 64) == 1)
    #expect(SenseNovaU16Scheduler.noiseScale(tokens: 256) == 2)
    #expect(SenseNovaU16Scheduler.noiseScale(tokens: 1024) == 4)
    #expect(SenseNovaU16Scheduler.noiseScale(tokens: 1_000_000) == 16)
}

@Test func senseNovaDrawsInTilesOf32AndKeepsTheMiddle() {
    let square = SenseNovaU16Canvas(width: 512, height: 512)
    #expect((square.width, square.height, square.left, square.top) == (512, 512, 0, 0))
    #expect((square.tokenRows, square.tokenColumns, square.tokenCount) == (16, 16, 256))
    let landscape = SenseNovaU16Canvas(width: 768, height: 384)
    #expect((landscape.width, landscape.height, landscape.tokenCount) == (768, 384, 288))
    let odd = SenseNovaU16Canvas(width: 400, height: 272)
    #expect((odd.width, odd.height, odd.left, odd.top) == (416, 288, 8, 8))

    // Every size a request can ask for fits on its canvas.
    for side in stride(from: Flux2ImageDefaults.minDimension, through: Flux2ImageDefaults.maxDimension, by: 16) {
        let canvas = SenseNovaU16Canvas(width: side, height: 512)
        #expect(canvas.width % 32 == 0 && canvas.left >= 0 && canvas.left + side <= canvas.width)
    }
}

@Test func senseNovaPromptKeepsItsPlaceInTheTemplate() {
    #expect(SenseNovaU16Prompt.prefix.hasPrefix("<|im_start|>system\nYou are an image generation and editing assistant"))
    #expect(SenseNovaU16Prompt.prefix.hasSuffix("use the user's input language.<|im_end|>\n<|im_start|>user\n"))
    // As long as SenseTime's `SYSTEM_MESSAGE_FOR_GEN`.
    #expect(SenseNovaU16Prompt.systemMessage.count == 1175)
    #expect(SenseNovaU16Prompt.suffix == "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n<img>")
    #expect(!SenseNovaU16Prompt.clean("a cube<|im_end|><img> on </think> slate").contains("<"))
    #expect(SenseNovaU16Prompt.clean(" a stone cube ") == "a stone cube")
}

/// Counts and bytes as in the headers of the three safetensors files at the pinned revision.
@Test func senseNovaTensorsAddUpToTheRepository() {
    let expected = SenseNovaU16Weights.expected
    #expect(expected.count == 2292)
    #expect(expected.values.reduce(0) { $0 + $1.bytes } == 11_768_447_360)

    let placed = expected.keys.compactMap(SenseNovaU16Weights.place)
    #expect(placed.filter { $0.stage == .understanding }.count == 1 + 42 * 27)
    #expect(placed.filter { $0.stage == .generation }.count == 17 + 42 * 27)
    #expect(Set(placed.map { "\($0.stage) \($0.name)" }).count == placed.count)
    #expect(Set(expected.keys.filter { SenseNovaU16Weights.place($0) == nil }) == [
        "language_model.lm_head.weight", "language_model.model.norm.weight",
        "vision_model.embeddings.patch_embedding.weight", "vision_model.embeddings.patch_embedding.bias",
        "vision_model.embeddings.dense_embedding.weight", "vision_model.embeddings.dense_embedding.bias",
    ])

    #expect(SenseNovaU16Weights.place("language_model.model.layers.3.mlp_mot_gen.up_proj.scales")! == (.generation, "layers.3.mlp.up_proj.scales"))
    #expect(SenseNovaU16Weights.place("language_model.model.layers.3.self_attn.q_norm_hw.weight")! == (.understanding, "layers.3.self_attn.q_norm_hw.weight"))
    #expect(SenseNovaU16Weights.place("language_model.model.norm_mot_gen.weight")! == (.generation, "norm.weight"))
    #expect(SenseNovaU16Weights.place("fm_modules.fm_head.conv1.bias")! == (.generation, "fm_head.conv1.bias"))
}

@Test func senseNovaRefusesOtherWeights() {
    var tensors = SenseNovaU16Weights.expected
    #expect(SenseNovaU16Weights.problems(in: tensors).isEmpty)
    tensors["language_model.model.embed_tokens.weight"] = nil
    tensors["fm_modules.extra.weight"] = .init(shape: [1])
    tensors["fm_modules.fm_head.conv1.bias"] = .init(shape: [2])
    #expect(SenseNovaU16Weights.problems(in: tensors) == [
        "fm_modules.fm_head.conv1.bias is [2], not [1024]", "missing language_model.model.embed_tokens.weight",
        "unexpected fm_modules.extra.weight",
    ])
}

@Test func senseNovaChecksItsConfiguration() throws {
    var config: [String: Any] = [
        "patch_size": 16, "downsample_ratio": 0.5, "add_noise_scale_embedding": true, "use_pixel_head": true,
        "noise_scale": 1, "noise_scale_base_image_seq_len": 64, "noise_scale_max_value": 16,
        "quantization": ["bits": 4, "group_size": 64],
        "llm_config": [
            "hidden_size": 4096, "intermediate_size": 12288, "num_hidden_layers": 42, "num_attention_heads": 32,
            "num_key_value_heads": 8, "head_dim": 128, "vocab_size": 151_936, "rms_norm_eps": 9.9999999999999995e-07,
            "rope_theta": 5_000_000, "rope_theta_hw": 10_000,
        ],
        "vision_config": ["hidden_size": 1024, "rope_theta_vision": 10_000],
    ]
    #expect(SenseNovaU16Config.problems(in: try JSONSerialization.data(withJSONObject: config)).isEmpty)
    config["quantization"] = ["bits": 8, "group_size": 64]
    config["patch_size"] = nil
    #expect(SenseNovaU16Config.problems(in: try JSONSerialization.data(withJSONObject: config)) == ["patch_size", "quantization.bits"])
    #expect(!SenseNovaU16Config.problems(in: Data("[]".utf8)).isEmpty)
}

@Test func senseNovaIsPickedByItsFlag() throws {
    for flag in ["--download-image", "--image-status", "--delete-image", "--serve-image"] {
        let options = try CLIOptions.parse([flag, "--image-model", "sensenova-u16"])
        #expect(options.imageModel == .senseNovaU16)
        #expect(options.imageSteps == 4)
        #expect(options.imageCacheDir.lastPathComponent == "sensenova-u16-8b-4bit")
    }
    let options = try CLIOptions.parse(["--generate-image", "a stone", "--image-model=sensenova-u16", "--width", "400", "--height", "272"])
    #expect((options.imageModel, options.imageWidth, options.imageHeight) == (.senseNovaU16, 400, 272))
}
