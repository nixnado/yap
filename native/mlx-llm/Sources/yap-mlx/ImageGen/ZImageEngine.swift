import Foundation
import MLX
import YapMLXCore

typealias ZImageEngine = LocalImageEngine<ZImagePipeline>
typealias ZImageWarmPipeline = WarmPipeline<ZImagePipeline>

/// `Z-Image-Turbo` 4-bit (Apache 2.0, 8 steps, no guidance), after mflux's `z_image`.
enum ZImagePipeline: Qwen3ImagePipeline {
    static let modelID = LocalImageModelID.zImageTurbo
    static let encoding = Qwen3PromptEncoding.zImage

    static func loadTransformer(from paths: ImageModelPaths) throws -> ZImageTransformer {
        try ZImageTransformer.load(from: paths.transformerDir)
    }

    static func loadDecoder(from paths: ImageModelPaths) throws -> ZImageVAEDecoder {
        try ZImageVAEDecoder.load(from: paths.vaeDir)
    }

    static func denoise(
        _ transformer: ZImageTransformer, conditioning promptEmbeds: MLXArray, job: ImageRenderJob, checkpoint: () throws -> Void
    ) throws -> MLXArray {
        let height = job.height / ZImageDims.vaeScaleFactor
        let width = job.width / ZImageDims.vaeScaleFactor
        // The frame axis stays in the shape so a seed gives mflux's noise.
        var latents = MLXRandom.normal([ZImageDims.latentChannels, 1, height, width], key: MLXRandom.key(job.seed))
            .asType(.bfloat16)
            .squeezed(axis: 1)
        let schedule = ZImageScheduler.buildSchedule(width: job.width, height: job.height, steps: job.steps)
        let conditioning = transformer.condition(
            captionFeatures: promptEmbeds, rows: height / ZImageDims.patchSize, columns: width / ZImageDims.patchSize)

        for step in 0..<job.steps {
            try checkpoint()
            let noise = transformer(latents, timestep: schedule.timesteps[step], conditioning: conditioning)
            let dt = MLXArray(schedule.sigmas[step + 1] - schedule.sigmas[step], dtype: latents.dtype)
            latents = latents + noise.asType(latents.dtype) * dt
            eval(latents)
        }
        return latents
    }

    static func decode(_ latents: MLXArray, with decoder: ZImageVAEDecoder, job: ImageRenderJob) -> MLXArray {
        decoder.decode(latents)
    }
}
