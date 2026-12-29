import Foundation
import MLX
import YapMLXCore

typealias SenseNovaU16Engine = LocalImageEngine<SenseNovaU16Pipeline>
typealias SenseNovaU16WarmPipeline = WarmPipeline<SenseNovaU16Pipeline>

/// `SenseNova-U1.6-8B-MoT` with its 4-step adapter merged, 4-bit (Apache 2.0, no guidance). It works on
/// pixels, so there is no decoder: the last step is the picture.
enum SenseNovaU16Pipeline: ImagePipeline {
    static let modelID = LocalImageModelID.senseNovaU16

    static func loadTextEncoder(from paths: ImageModelPaths) throws -> SenseNovaU16TextEncoder {
        try SenseNovaU16TextEncoder.load(from: paths.root)
    }

    static func loadTransformer(from paths: ImageModelPaths) throws -> SenseNovaU16Transformer {
        try SenseNovaU16Transformer.load(from: paths.root)
    }

    static func loadDecoder(from paths: ImageModelPaths) throws {}

    static func encode(
        _ prompt: String, tokenizer: Flux2Qwen3Tokenizer, encoder: SenseNovaU16TextEncoder
    ) -> [SenseNovaU16KeyValues] {
        let words = tokenizer.encode(SenseNovaU16Prompt.clean(prompt)).prefix(SenseNovaU16Prompt.maxPromptTokens)
        return encoder(
            tokenizer.encodeTemplate(SenseNovaU16Prompt.prefix) + words
                + tokenizer.encodeTemplate(SenseNovaU16Prompt.suffix))
    }

    static func denoise(
        _ transformer: SenseNovaU16Transformer, conditioning prompt: [SenseNovaU16KeyValues], job: ImageRenderJob,
        checkpoint: () throws -> Void
    ) throws -> MLXArray {
        let canvas = SenseNovaU16Canvas(width: job.width, height: job.height)
        let times = SenseNovaU16Scheduler.timesteps(steps: job.steps)
        let noiseScale = SenseNovaU16Scheduler.noiseScale(tokens: canvas.tokenCount)
        let rotary = SenseNovaU16Rotary.image(
            rows: canvas.tokenRows, columns: canvas.tokenColumns, time: prompt[0].keys.dim(2))

        // Channels come first in the noise, and the key is split, so a seed draws what it does in the reference.
        let noise = MLXRandom.normal([1, 3, canvas.height, canvas.width], key: MLXRandom.split(key: MLXRandom.key(job.seed)).1)
        var image = (noise * noiseScale).asType(.bfloat16).transposed(0, 2, 3, 1)

        for step in 0..<job.steps {
            try checkpoint()
            let picture = transformer(
                image, time: times[step], noiseScale: noiseScale, canvas: canvas, rotary: rotary, prompt: prompt)
            image = image + (times[step + 1] - times[step]) * ((picture - image) / (1 - times[step]))
            eval(image)
            // A step works with buffers of many sizes; without this they add up to gigabytes.
            Memory.clearCache()
        }
        return image
    }

    static func decode(_ image: MLXArray, with decoder: Void, job: ImageRenderJob) -> MLXArray {
        let canvas = SenseNovaU16Canvas(width: job.width, height: job.height)
        return image[0..., canvas.top..<(canvas.top + job.height), canvas.left..<(canvas.left + job.width), 0...]
    }
}
