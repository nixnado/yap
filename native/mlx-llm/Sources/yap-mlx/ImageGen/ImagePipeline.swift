import Foundation
import MLX
import YapMLXCore

// MARK: - Adding a model

/// One image model: something that reads the prompt, a transformer that denoises, and a decoder.
/// `LocalImageEngine` and `WarmPipeline` run any of them, so a model says only what is its own. Models that
/// read the prompt with the shared Qwen3-4B encoder conform to `Qwen3ImagePipeline`.
protocol ImagePipeline: Sendable {
    associatedtype TextEncoder
    /// What the transformer gets to know about the prompt.
    associatedtype Conditioning
    associatedtype Transformer
    /// `Void` for a model that draws pixels itself.
    associatedtype Decoder

    static var modelID: LocalImageModelID { get }

    static func loadTextEncoder(from paths: ImageModelPaths) throws -> TextEncoder
    static func loadTransformer(from paths: ImageModelPaths) throws -> Transformer
    static func loadDecoder(from paths: ImageModelPaths) throws -> Decoder

    /// Returns evaluated arrays, so that the encoder can be freed.
    static func encode(_ prompt: String, tokenizer: Flux2Qwen3Tokenizer, encoder: TextEncoder) -> Conditioning

    /// Runs every step from seeded noise. `checkpoint` throws when the render was cancelled.
    static func denoise(
        _ transformer: Transformer, conditioning: Conditioning, job: ImageRenderJob, checkpoint: () throws -> Void
    ) throws -> MLXArray

    /// Turns final latents into `[1, H, W, 3]` in `[-1, 1]`.
    static func decode(_ latents: MLXArray, with decoder: Decoder, job: ImageRenderJob) -> MLXArray
}

/// Where a model id becomes the code that runs it.
enum ImagePipelines {
    static func engine(for model: LocalImageModelID, cacheDir: URL) -> any ImageEngine {
        switch model {
        case .flux2Klein4B: return Flux2ImageEngine(cacheDir: cacheDir)
        case .zImageTurbo: return ZImageEngine(cacheDir: cacheDir)
        case .flux3Klein: return Flux3ImageEngine(cacheDir: cacheDir)
        case .senseNovaU16: return SenseNovaU16Engine(cacheDir: cacheDir)
        }
    }

    static func warm(for model: LocalImageModelID, modelDir: URL) async throws -> any WarmImagePipeline {
        switch model {
        case .flux2Klein4B: return try await Flux2WarmPipeline.load(modelDir: modelDir)
        case .zImageTurbo: return try await ZImageWarmPipeline.load(modelDir: modelDir)
        case .flux3Klein: return try await Flux3WarmPipeline.load(modelDir: modelDir)
        case .senseNovaU16: return try await SenseNovaU16WarmPipeline.load(modelDir: modelDir)
        }
    }
}

/// A model that stays in memory between renders (`yap-mlx --serve-image`).
protocol WarmImagePipeline: Sendable {
    var loadSeconds: Double { get }
    func render(_ request: ImageServeRequest) throws -> ImageGenerationResult
}

// MARK: - Shared by both ways to run

/// A request with every value settled: sizes are multiples of 16 and the prompt went through the guardrail.
struct ImageRenderJob: Sendable {
    let prompt: String
    let width: Int
    let height: Int
    let steps: Int
    let seed: UInt64

    init(prompt: String, width: Int, height: Int, steps: Int, seed: UInt64?) {
        // Enforce the strict non-human rule (zero exceptions) at the engine boundary, whatever the model.
        self.prompt = Flux2PromptGuardrail.sanitize(prompt)
        self.width = Flux2ImageDefaults.sanitizeDimension(width)
        self.height = Flux2ImageDefaults.sanitizeDimension(height)
        self.steps = Flux2ImageDefaults.sanitizeSteps(steps)
        self.seed = seed ?? UInt64.random(in: 0..<UInt64(UInt32.max))
    }

    func result(png: Data, seconds: Double, peakBytes: Int, savedPath: String?) -> ImageGenerationResult {
        ImageGenerationResult(
            pngData: png, width: width, height: height, steps: steps, seed: seed, sanitizedPrompt: prompt,
            generationSeconds: seconds, peakMemoryGB: Double(peakBytes) / 1_000_000_000, savedPath: savedPath)
    }

    static func save(_ png: Data, to path: String) throws -> String {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url, options: .atomic)
        return url.path
    }

    static func log(_ line: String) {
        FileHandle.standardError.write(Data("yap-mlx: \(line)\n".utf8))
    }
}

/// A model that reads the prompt with the Qwen3-4B encoder.
protocol Qwen3ImagePipeline: ImagePipeline where TextEncoder == Flux2Qwen3TextEncoder, Conditioning == MLXArray {
    static var encoding: Qwen3PromptEncoding { get }
}

extension Qwen3ImagePipeline {
    static func loadTextEncoder(from paths: ImageModelPaths) throws -> Flux2Qwen3TextEncoder {
        try Flux2Qwen3TextEncoder.load(from: paths.textEncoderDir, encoding: encoding)
    }

    static func encode(
        _ prompt: String, tokenizer: Flux2Qwen3Tokenizer, encoder: Flux2Qwen3TextEncoder
    ) -> MLXArray {
        let embeds = encoder.promptEmbeds(for: encoding.frame(promptIDs: tokenizer.encode(prompt)))
        eval(embeds)
        return embeds
    }
}

// MARK: - Staged (0 idle RAM)

/// Runs the stages of a model one after another, freeing each component and calling
/// `Memory.clearCache()` right after its last use, so the peak is that of the largest stage and nothing
/// stays behind:
///   1. text encoder (only the layers the model reads)
///   2. transformer
///   3. image decoder and PNG
actor LocalImageEngine<Pipeline: ImagePipeline>: ImageEngine {
    private let downloader: ImageModelDownloader
    private let gpuSemaphore = AsyncSemaphore(permits: 1)

    nonisolated var modelID: LocalImageModelID { Pipeline.modelID }

    init(cacheDir: URL = Pipeline.modelID.defaultCacheDir) {
        self.downloader = ImageModelDownloader(model: Pipeline.modelID, cacheDir: cacheDir)
    }

    func status() async -> ImageModelStatus {
        downloader.status
    }

    func generate(_ request: ImageGenerationRequest) async throws -> ImageGenerationResult {
        guard request.modelID == modelID else {
            throw ImageModelError.invalidRequest("\(modelID.rawValue) cannot answer for \(request.modelID.rawValue)")
        }
        guard !request.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ImageModelError.invalidRequest("prompt must not be empty")
        }

        // Never downloads by itself: gigabytes of weights are the user's choice.
        guard let modelDir = downloader.resolveExistingModelDir(overridePath: request.modelPath) else {
            throw request.modelPath.map(ImageModelError.missingFile) ?? ImageModelError.notDownloaded(modelID)
        }

        await gpuSemaphore.wait()
        defer {
            Task { await gpuSemaphore.signal() }
        }

        // Load the tokenizer asynchronously before entering the detached GPU stages.
        let paths = ImageModelPaths(model: modelID, root: modelDir)
        let tokenizer = try await Flux2Qwen3Tokenizer.load(from: paths.tokenizerDir)
        return try await Task.detached(priority: .userInitiated) {
            try Self.runStages(paths: paths, tokenizer: tokenizer, request: request)
        }.value
    }

    private static func runStages(
        paths: ImageModelPaths, tokenizer: Flux2Qwen3Tokenizer, request: ImageGenerationRequest
    ) throws -> ImageGenerationResult {
        let start = CFAbsoluteTimeGetCurrent()
        Memory.clearCache()
        Memory.peakMemory = 0
        let job = ImageRenderJob(
            prompt: request.prompt, width: request.width, height: request.height, steps: request.steps,
            seed: request.seed)

        var stageMs: [Int] = []
        func stage<T>(_ body: () throws -> T) throws -> T {
            try Task.checkCancellation()
            let began = CFAbsoluteTimeGetCurrent()
            let value = try body()
            Memory.clearCache()
            stageMs.append(Int((CFAbsoluteTimeGetCurrent() - began) * 1000))
            return value
        }

        let conditioning = try stage {
            let encoder = try Pipeline.loadTextEncoder(from: paths)
            return Pipeline.encode(job.prompt, tokenizer: tokenizer, encoder: encoder)
        }
        let latents = try stage {
            let transformer = try Pipeline.loadTransformer(from: paths)
            return try Pipeline.denoise(
                transformer, conditioning: conditioning, job: job, checkpoint: Task.checkCancellation)
        }
        let png = try stage {
            let decoder = try Pipeline.loadDecoder(from: paths)
            return try Flux2PNGEncoder.encodeRGBPNG(decodedNHWC: Pipeline.decode(latents, with: decoder, job: job))
        }

        let peakBytes = Memory.peakMemory
        let seconds = CFAbsoluteTimeGetCurrent() - start
        let savedPath = try request.outputPath.flatMap { $0.isEmpty ? nil : try ImageRenderJob.save(png, to: $0) }
        ImageRenderJob.log(String(
            format: "%@ generated %dx%d (%d-step) PNG in %.2fs (text=%dms dit=%dms vae=%dms peak=%.2fGB seed=%llu)",
            Pipeline.modelID.rawValue, job.width, job.height, job.steps, seconds, stageMs[0], stageMs[1], stageMs[2],
            Double(peakBytes) / 1_000_000_000, job.seed))
        return job.result(png: png, seconds: seconds, peakBytes: peakBytes, savedPath: savedPath)
    }
}

// MARK: - Warm

/// Keeps a whole model in memory across renders, which saves reading the weights for every cover, and
/// clears the intermediate GPU caches after each one.
final class WarmPipeline<Pipeline: ImagePipeline>: WarmImagePipeline, @unchecked Sendable {
    let loadSeconds: Double
    private let tokenizer: Flux2Qwen3Tokenizer
    private let textEncoder: Pipeline.TextEncoder
    private let transformer: Pipeline.Transformer
    private let decoder: Pipeline.Decoder

    private init(paths: ImageModelPaths, tokenizer: Flux2Qwen3Tokenizer, startedAt start: CFAbsoluteTime) throws {
        self.tokenizer = tokenizer
        textEncoder = try Pipeline.loadTextEncoder(from: paths)
        transformer = try Pipeline.loadTransformer(from: paths)
        decoder = try Pipeline.loadDecoder(from: paths)
        Memory.clearCache()
        loadSeconds = CFAbsoluteTimeGetCurrent() - start
    }

    static func load(modelDir: URL) async throws -> WarmPipeline {
        let start = CFAbsoluteTimeGetCurrent()
        let paths = ImageModelPaths(model: Pipeline.modelID, root: modelDir)
        let tokenizer = try await Flux2Qwen3Tokenizer.load(from: paths.tokenizerDir)
        return try await Task.detached(priority: .userInitiated) {
            try WarmPipeline(paths: paths, tokenizer: tokenizer, startedAt: start)
        }.value
    }

    func render(_ request: ImageServeRequest) throws -> ImageGenerationResult {
        defer { Memory.clearCache() }
        return try autoreleasepool {
            let start = CFAbsoluteTimeGetCurrent()
            Memory.peakMemory = 0
            let job = ImageRenderJob(
                prompt: request.prompt, width: request.width, height: request.height, steps: request.steps,
                seed: request.seed)

            let conditioning = Pipeline.encode(job.prompt, tokenizer: tokenizer, encoder: textEncoder)
            let latents = try Pipeline.denoise(transformer, conditioning: conditioning, job: job, checkpoint: {})
            let png = try Flux2PNGEncoder.encodeRGBPNG(decodedNHWC: Pipeline.decode(latents, with: decoder, job: job))

            let peakBytes = max(Memory.peakMemory, Memory.activeMemory)
            let savedPath = try ImageRenderJob.save(png, to: request.output)
            let seconds = CFAbsoluteTimeGetCurrent() - start
            ImageRenderJob.log(String(
                format: "warm %@ %dx%d (%d-step) in %.2fs (peak=%.2fGB seed=%llu)",
                Pipeline.modelID.rawValue, job.width, job.height, job.steps, seconds,
                Double(peakBytes) / 1_000_000_000, job.seed))
            return job.result(png: png, seconds: seconds, peakBytes: peakBytes, savedPath: savedPath)
        }
    }
}
