import Foundation
import MLX
import YapMLXCore

typealias Flux3ImageEngine = LocalImageEngine<Flux3Pipeline>
typealias Flux3WarmPipeline = WarmPipeline<Flux3Pipeline>

/// `FLUX.3-Image-Klein` 4-bit (BFL License, 4 steps, distilled flow map), after mflux's `flux3`. Its latents
/// and its decoder are those of FLUX.2.
enum Flux3Pipeline: Qwen3ImagePipeline {
    static let modelID = LocalImageModelID.flux3Klein
    static let encoding = Qwen3PromptEncoding.flux3

    static func loadTransformer(from paths: ImageModelPaths) throws -> Flux3Transformer {
        try Flux3Transformer.load(from: paths.transformerDir)
    }

    static func loadDecoder(from paths: ImageModelPaths) throws -> Flux2VAEDecoderOnly {
        try Flux2VAEDecoderOnly.load(from: paths.vaeDir)
    }

    static func denoise(
        _ transformer: Flux3Transformer, conditioning promptEmbeds: MLXArray, job: ImageRenderJob, checkpoint: () throws -> Void
    ) throws -> MLXArray {
        let rows = job.height / Flux3KleinDims.downsampling
        let columns = job.width / Flux3KleinDims.downsampling
        // Noise is rounded to bfloat16, but the picture is stepped in float32.
        var latents = MLXRandom.normal([1, rows * columns, Flux3KleinDims.inChannels], key: MLXRandom.key(job.seed))
            .asType(.bfloat16)
            .asType(.float32)
        let positions = Flux3Transformer.Positions(rows: rows, columns: columns, textLength: promptEmbeds.dim(1))
        let times = Flux3FlowMapScheduler.timesteps(steps: job.steps)

        for step in 0..<job.steps {
            try checkpoint()
            let velocity = transformer(
                latents, promptEmbeds: promptEmbeds, timestep: times[step], target: times[step + 1],
                positions: positions)
            latents = latents + (times[step + 1] - times[step]) * velocity
            eval(latents)
        }
        return latents
    }

    static func decode(_ latents: MLXArray, with decoder: Flux2VAEDecoderOnly, job: ImageRenderJob) -> MLXArray {
        decoder.decodePackedLatents(
            latents, latentHeight: job.height / Flux3KleinDims.downsampling,
            latentWidth: job.width / Flux3KleinDims.downsampling)
    }
}
