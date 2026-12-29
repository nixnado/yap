import Foundation
import MLX
import MLXNN
import YapMLXCore

/// The 16-channel `AutoencoderKL` decoder of Z-Image. Its layers are those of the FLUX.2 decoder; only the
/// latent width and the scaling differ, and there is no batch norm or `post_quant_conv`.
final class ZImageVAEDecoder: Module {
    @ModuleInfo(key: "decoder") var decoder: Flux2Decoder

    override init() {
        self._decoder.wrappedValue = Flux2Decoder(inChannels: ZImageDims.latentChannels)
        super.init()
    }

    /// `[16, H, W]` latents to `[1, 8H, 8W, 3]` in `[-1, 1]`.
    func decode(_ latents: MLXArray) -> MLXArray {
        let scaled = latents.asType(.bfloat16) / ZImageDims.vaeScalingFactor + ZImageDims.vaeShiftFactor
        return decoder(scaled.transposed(1, 2, 0).expandedDimensions(axis: 0))
    }

    static func load(from directory: URL) throws -> ZImageVAEDecoder {
        let weights = try flux2LoadSafetensorsDirectory(at: directory) { ZImageWeightKeys.vae($0) }
        let vae = ZImageVAEDecoder()
        try flux2ApplyFlatWeights(into: vae, mapping: weights, component: "vae")
        eval(vae.parameters())
        return vae
    }
}
