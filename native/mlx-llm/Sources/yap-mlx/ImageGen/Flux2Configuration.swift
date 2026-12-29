import Foundation
import MLX
import MLXNN
import YapMLXCore

/// Errors thrown while downloading, loading or running any local image model.
enum ImageModelError: Error, LocalizedError {
    case notDownloaded(LocalImageModelID)
    case missingFile(String)
    case missingTensor(String)
    case weightLoadFailed(String)
    case tokenizerLoadFailed(String)
    case downloadFailed(String)
    case pngEncodeFailed(String)
    case nonFiniteLatents(String)
    case invalidRequest(String)

    var errorDescription: String? {
        switch self {
        case .notDownloaded(let model):
            return "\(model.displayName) is not downloaded yet. Download it in Settings → Models or run `yap-mlx --download-image --image-model \(model.rawValue)`."
        case .missingFile(let path):
            return "Image model: missing model file \(path)"
        case .missingTensor(let key):
            return "Image model: missing tensor \(key)"
        case .weightLoadFailed(let detail):
            return "Image model: failed to load weights: \(detail)"
        case .tokenizerLoadFailed(let detail):
            return "Image model: failed to load Qwen3 tokenizer: \(detail)"
        case .downloadFailed(let detail):
            return "Image model: download failed: \(detail)"
        case .pngEncodeFailed(let detail):
            return "Image model: failed to encode PNG: \(detail)"
        case .nonFiniteLatents(let detail):
            return "Image model: non-finite values detected: \(detail)"
        case .invalidRequest(let detail):
            return "Image model: invalid request: \(detail)"
        }
    }
}

/// Constructs an empty pre-quantized `QuantizedLinear` whose packed uint32 weight / BF16 scales / BF16 biases
/// match every 4-bit image model alo runs (`groupSize: 64, bits: 4, mode: .affine`) without allocating
/// throwaway float weights.
func flux2PreQuantizedLinear(
    _ inputDim: Int,
    _ outputDim: Int,
    bias: Bool = false,
    groupSize: Int = Flux2KleinDims.quantizationGroupSize,
    bits: Int = Flux2KleinDims.quantizationBits
) -> QuantizedLinear {
    precondition(inputDim % groupSize == 0, "inputDim \(inputDim) must be divisible by groupSize \(groupSize)")
    precondition((inputDim * bits) % 32 == 0, "inputDim*bits must pack evenly into uint32")
    let packedCols = (inputDim * bits) / 32
    let numGroups = inputDim / groupSize
    let weight = MLXArray.zeros([outputDim, packedCols], dtype: .uint32)
    let scales = MLXArray.zeros([outputDim, numGroups], dtype: .bfloat16)
    let biases = MLXArray.zeros([outputDim, numGroups], dtype: .bfloat16)
    let linearBias: MLXArray? = bias ? MLXArray.zeros([outputDim], dtype: .bfloat16) : nil
    return QuantizedLinear(
        weight: weight,
        bias: linearBias,
        scales: scales,
        biases: biases,
        groupSize: groupSize,
        bits: bits,
        mode: .affine)
}

/// Pre-quantized 4-bit embedding layer matching `mlx-community/FLUX.2-Klein-4B-4bit`'s `embed_tokens`
/// without allocating a full unquantized float embedding matrix.
final class Flux2QuantizedEmbedding: Module {
    let groupSize: Int
    let bits: Int

    @ParameterInfo(key: "weight") var weight: MLXArray
    @ParameterInfo(key: "scales") var scales: MLXArray
    @ParameterInfo(key: "biases") var biases: MLXArray

    init(
        embeddingCount: Int,
        dimensions: Int,
        groupSize: Int = Flux2TextEncoderDims.quantizationGroupSize,
        bits: Int = Flux2TextEncoderDims.quantizationBits
    ) {
        self.groupSize = groupSize
        self.bits = bits
        let packedCols = (dimensions * bits) / 32
        let numGroups = dimensions / groupSize
        self._weight.wrappedValue = MLXArray.zeros([embeddingCount, packedCols], dtype: .uint32)
        self._scales.wrappedValue = MLXArray.zeros([embeddingCount, numGroups], dtype: .bfloat16)
        self._biases.wrappedValue = MLXArray.zeros([embeddingCount, numGroups], dtype: .bfloat16)
        super.init()
    }

    func callAsFunction(_ indices: MLXArray) -> MLXArray {
        let origShape = indices.shape
        let flat = indices.flattened()
        let out = MLX.dequantized(
            weight[flat],
            scales: scales[flat],
            biases: biases[flat],
            groupSize: groupSize,
            bits: bits,
            mode: .affine)
        return out.reshaped(origShape + [-1])
    }
}

/// Loads all `*.safetensors` shard files in `directory` (sorted by filename). `rename` gives each tensor the
/// name this package's modules use, or nil to discard it at once (unused text encoder layers, VAE encoders).
func flux2LoadSafetensorsDirectory(
    at directory: URL,
    rename: (String) -> String? = { $0 }
) throws -> [String: MLXArray] {
    let fm = FileManager.default
    guard fm.fileExists(atPath: directory.path) else {
        throw ImageModelError.missingFile(directory.path)
    }
    let entries = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "safetensors" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    guard !entries.isEmpty else {
        throw ImageModelError.missingFile("\(directory.path)/*.safetensors")
    }

    var merged: [String: MLXArray] = [:]
    for url in entries {
        let shard: [String: MLXArray]
        do {
            shard = try MLX.loadArrays(url: url)
        } catch {
            throw ImageModelError.weightLoadFailed("\(url.path): \(error)")
        }
        for (key, value) in shard {
            guard let name = rename(key) else { continue }
            merged[name] = value
        }
    }
    return merged
}

/// Applies a flat `[String: MLXArray]` mapping onto an MLX `Module` with strict `.all` verification.
func flux2ApplyFlatWeights(into module: Module, mapping: [String: MLXArray], component: String) throws {
    let parameters = ModuleParameters.unflattened(mapping)
    do {
        try module.update(parameters: parameters, verify: .all)
    } catch {
        throw ImageModelError.weightLoadFailed("\(component): \(error)")
    }
}
