import Foundation

// MARK: - FLUX.3-Image-Klein Architecture Constants

/// FLUX.3-Image-Klein (5.6B) transformer constants, as in mflux's `flux3` and the headers of
/// `mflux-community/flux-3-image-klein-mflux-q4`.
public enum Flux3KleinDims {
    /// 32 latent channels in 2 x 2 patches: the latent space of FLUX.2.
    public static let inChannels = 128
    public static let innerDim = 3072
    public static let numHeads = 24
    public static let headDim = 128
    /// Blocks in which image and text each attend only to themselves.
    public static let numModeLayers = 5
    /// Blocks over image and text together.
    public static let numSingleLayers = 28
    public static let mlpRatio = 3
    public static let timestepChannels = 256
    public static let normEps: Float = 1e-6
    public static let ropeTheta = 10_000.0
    public static let ropeAxes = [32, 32, 32, 32]
    /// Image rows and columns count in half steps.
    public static let imageRopeScale = 0.5
    /// Pixels per image token.
    public static let downsampling = 16
}

/// The names this package gives tensors that mflux keeps in dictionaries by mode.
public enum Flux3WeightKeys {
    /// Nil for the tensors that only read reference images (`image_cond`), which text-to-image never runs.
    public static func transformer(_ key: String) -> String? {
        guard !key.contains(".image_cond.") else { return nil }
        for (from, to) in [
            ("mode_blocks.image.", "image_mode_blocks."), ("x_embedders.image.", "x_embedder."),
            ("early_stream_modulations.image.", "early_image_modulation."),
            ("early_stream_modulations.txt.", "early_text_modulation."),
            ("single_stream_modulations.image.", "single_image_modulation."),
            ("single_stream_modulations.txt.", "single_text_modulation."),
        ] where key.hasPrefix(from) {
            return to + key.dropFirst(from.count)
        }
        return key
    }
}

// MARK: - Rotary Embedding

/// Rotary tables of FLUX.3, with the angles in double precision as in the reference.
public enum Flux3RoPE {
    /// `(time, row, column, position)` of every image token, row by row.
    public static func imageIDs(height: Int, width: Int) -> [[Double]] {
        (0..<height).flatMap { row in
            (0..<width).map { column in
                [0, Double(row) * Flux3KleinDims.imageRopeScale, Double(column) * Flux3KleinDims.imageRopeScale, 0]
            }
        }
    }

    public static func textIDs(count: Int) -> [[Double]] {
        (0..<count).map { [0, 0, 0, Double($0)] }
    }

    /// Cosines and sines, 64 of each per token, flattened.
    public static func table(_ ids: [[Double]]) -> (cos: [Float], sin: [Float]) {
        let frequencies = Flux3KleinDims.ropeAxes.map { dim in
            stride(from: 0, to: dim, by: 2).map { 1 / pow(Flux3KleinDims.ropeTheta, Double($0) / Double(dim)) }
        }
        var cosines: [Float] = []
        var sines: [Float] = []
        for id in ids {
            for (axis, axisFrequencies) in frequencies.enumerated() {
                for frequency in axisFrequencies {
                    cosines.append(Float(cos(id[axis] * frequency)))
                    sines.append(Float(sin(id[axis] * frequency)))
                }
            }
        }
        return (cosines, sines)
    }
}

// MARK: - Scheduler

/// mflux's `Flux3FlowMapScheduler`. The distilled model is a flow map: each step is told the time it
/// starts from and the time it jumps to.
public enum Flux3FlowMapScheduler {
    public static let alpha: Float = 6.93

    /// `steps + 1` times from 1 to 0.
    public static func timesteps(steps: Int, alpha: Float = alpha) -> [Float] {
        let count = max(1, steps)
        return (0...count).map { index in
            let t = 1 - Float(index) / Float(count)
            return alpha * t / (1 + (alpha - 1) * t)
        }
    }
}
