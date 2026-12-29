import Foundation

// MARK: - Z-Image-Turbo Architecture Constants

/// Z-Image-Turbo (S3-DiT, 6B) transformer constants, as in mflux's `z_image` and the headers of
/// `mflux-community/z-image-turbo-mflux-q4`.
public enum ZImageDims {
    public static let latentChannels = 16
    public static let patchSize = 2
    /// 2 x 2 x 16.
    public static let patchDim = patchSize * patchSize * latentChannels
    public static let dim = 3840
    public static let numHeads = 30
    public static let headDim = 128
    public static let numLayers = 30
    public static let numRefinerLayers = 2
    public static let feedForwardDim = 10_240
    public static let captionDim = 2560
    public static let timestepFrequencies = 256
    public static let timestepHiddenDim = 1024
    public static let timestepDim = 256
    public static let timestepScale: Float = 1000
    public static let normEps: Float = 1e-5
    public static let finalNormEps: Float = 1e-6
    public static let ropeTheta: Float = 256
    /// Sequence, row and column.
    public static let ropeAxes = [32, 48, 48]
    /// Captions and images are padded with learned tokens to a multiple of this.
    public static let sequenceMultiple = 32

    public static let vaeScaleFactor = 8
    public static let vaeScalingFactor: Float = 0.3611
    public static let vaeShiftFactor: Float = 0.1159
}

/// The names this package gives tensors that mflux keeps in lists, dictionaries or wrapper modules.
public enum ZImageWeightKeys {
    public static func transformer(_ key: String) -> String {
        var key = key
        for (from, to) in [
            ("all_x_embedder.2-1.", "x_embedder."), ("all_final_layer.2-1.", "final_layer."),
            ("cap_embedder.0.", "cap_norm."), ("cap_embedder.1.", "cap_proj."),
        ] where key.hasPrefix(from) {
            key = to + key.dropFirst(from.count)
        }
        return key
            .replacingOccurrences(of: ".adaLN_modulation.0.", with: ".adaLN_modulation.")
            .replacingOccurrences(of: ".to_out.0.", with: ".to_out.")
    }

    /// Nil for the image encoder, which text-to-image never runs. What is left has the layout of the
    /// FLUX.2 decoder.
    public static func vae(_ key: String) -> String? {
        guard key.hasPrefix("decoder.") else { return nil }
        return key
            .replacingOccurrences(of: "decoder.conv_in.conv.", with: "decoder.conv_in.")
            .replacingOccurrences(of: "decoder.conv_out.conv.", with: "decoder.conv_out.")
            .replacingOccurrences(of: "decoder.conv_norm_out.norm.", with: "decoder.conv_norm_out.")
            .replacingOccurrences(of: ".to_out.0.", with: ".to_out.")
    }
}

// MARK: - Scheduler

/// mflux's `LinearScheduler` with the resolution-dependent shift Z-Image-Turbo asks for
/// (`requires_sigma_shift`, base shift 0.5 at 256 tokens, 1.15 at 4096).
public enum ZImageScheduler {
    public struct Schedule: Equatable, Sendable {
        /// `1 - sigma`: what the transformer is told, before its own scale of 1000.
        public let timesteps: [Float]
        /// `steps + 1` noise levels, from 1 to 0.
        public let sigmas: [Float]
    }

    public static func shift(width: Int, height: Int) -> Double {
        let slope = (1.15 - 0.5) / Double(4096 - 256)
        return slope * Double(width * height) / 256 + (0.5 - slope * 256)
    }

    public static func buildSchedule(width: Int, height: Int, steps: Int) -> Schedule {
        let count = max(1, steps)
        let expMu = exp(Float(shift(width: width, height: height)))
        let last = 1 / Float(count)
        let sigmas = (0..<count).map { index -> Float in
            let fraction = count == 1 ? 0 : Float(index) / Float(count - 1)
            let linear = 1 + fraction * (last - 1)
            return expMu / (expMu + (1 / linear - 1))
        }
        return Schedule(timesteps: sigmas.map { 1 - $0 }, sigmas: sigmas + [0])
    }
}
