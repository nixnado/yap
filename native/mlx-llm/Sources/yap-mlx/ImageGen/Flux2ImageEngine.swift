import Foundation
import MLX
import YapMLXCore

typealias Flux2ImageEngine = LocalImageEngine<Flux2Pipeline>
typealias Flux2WarmPipeline = WarmPipeline<Flux2Pipeline>

/// `FLUX.2-Klein-4B-4bit` (Apache 2.0): 2 steps for covers, 4 for spoken pictures.
enum Flux2Pipeline: Qwen3ImagePipeline {
    static let modelID = LocalImageModelID.flux2Klein4B
    static let encoding = Qwen3PromptEncoding.flux2

    static func loadTransformer(from paths: ImageModelPaths) throws -> Flux2Transformer {
        try Flux2Transformer.load(from: paths.transformerDir)
    }

    static func loadDecoder(from paths: ImageModelPaths) throws -> Flux2VAEDecoderOnly {
        try Flux2VAEDecoderOnly.load(from: paths.vaeDir)
    }

    static func denoise(
        _ transformer: Flux2Transformer, conditioning promptEmbeds: MLXArray, job: ImageRenderJob, checkpoint: () throws -> Void
    ) throws -> MLXArray {
        let (latentHeight, latentWidth) = latentSize(job)
        // Initial packed noise `[1, H_p * W_p, 128]` matching mflux's exact seed layout.
        var latents = MLXRandom.normal(
            [1, Flux2KleinDims.inChannels, latentHeight, latentWidth], key: MLXRandom.key(job.seed)
        ).asType(.bfloat16)
            .reshaped([1, Flux2KleinDims.inChannels, latentHeight * latentWidth])
            .transposed(0, 2, 1)

        let schedule = Flux2Scheduler.buildSchedule(width: job.width, height: job.height, steps: job.steps)
        let (ropeCos, ropeSin) = transformer.precomputeRoPE(
            txtIDs: textIDs(count: promptEmbeds.dim(1)), imgIDs: imageIDs(height: latentHeight, width: latentWidth))
        eval(latents, ropeCos, ropeSin)

        for step in 0..<job.steps {
            try checkpoint()
            let noise = transformer(
                hiddenStates: latents,
                encoderHiddenStates: promptEmbeds,
                timestep: schedule.timesteps[step],
                ropeCos: ropeCos,
                ropeSin: ropeSin)
            let dt = MLXArray(schedule.sigmas[step + 1] - schedule.sigmas[step], dtype: latents.dtype)
            latents = latents + dt * noise.asType(latents.dtype)
            eval(latents)
        }
        return latents
    }

    static func decode(_ latents: MLXArray, with decoder: Flux2VAEDecoderOnly, job: ImageRenderJob) -> MLXArray {
        let (latentHeight, latentWidth) = latentSize(job)
        return decoder.decodePackedLatents(latents, latentHeight: latentHeight, latentWidth: latentWidth)
    }

    private static func latentSize(_ job: ImageRenderJob) -> (height: Int, width: Int) {
        let pixels = Flux2KleinDims.vaeScaleFactor * Flux2KleinDims.patchSize
        return (job.height / pixels, job.width / pixels)
    }

    /// `[S, 4]`: `(t=0, h=0, w=0, token)`.
    private static func textIDs(count: Int) -> MLXArray {
        let zeros = MLXArray.zeros([count], dtype: .int32)
        return MLX.stacked([zeros, zeros, zeros, MLXArray(0..<Int32(count))], axis: 1)
    }

    /// `[H_p * W_p, 4]`: `(t=0, h, w, layer=0)`.
    private static func imageIDs(height: Int, width: Int) -> MLXArray {
        let rows = MLX.broadcast(MLXArray(0..<Int32(height)).expandedDimensions(axis: 1), to: [height, width])
        let columns = MLX.broadcast(MLXArray(0..<Int32(width)).expandedDimensions(axis: 0), to: [height, width])
        let zeros = MLXArray.zeros([height * width], dtype: .int32)
        return MLX.stacked([zeros, rows.reshaped([-1]), columns.reshaped([-1]), zeros], axis: 1)
    }
}
