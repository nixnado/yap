import CoreImage
import Foundation
import MLX
import MLXLMCommon
import MLXNN
import MLXVLM
import YapMLXCore

/// The image and audio side of the loaded text model.
///
/// Text requests keep using `LLMModelFactory`'s model untouched. The first image or clip builds the same
/// checkpoint's `MLXVLM` model around the text model's own weight arrays, so the language weights exist
/// once in memory, and then reads only the encoder that request needs (E2B: 335 MB vision, 611 MB audio)
/// from the files that are already downloaded. Dropping this object gives those bytes back.
///
/// Not thread safe: used only while holding the GPU lease.
final class MultimodalModel: @unchecked Sendable {
    private enum Family: String {
        case gemma4
        case qwen35 = "qwen3_5"
    }

    let context: ModelContext
    private let family: Family
    private let directory: URL
    private let configuration: Configuration
    private let quantization: BaseConfiguration.PerLayerQuantization?
    private var hasVision = false
    private var audio: AudioInput?

    private struct Configuration: Decodable {
        struct Text: Decodable {
            let hiddenSize: Int
            enum CodingKeys: String, CodingKey { case hiddenSize = "hidden_size" }
        }
        let modelType: String
        let text: Text?
        let audio: Gemma4AudioConfiguration?
        let audioToken: Int?
        let audioStart: Int?
        let audioEnd: Int?

        enum CodingKeys: String, CodingKey {
            case modelType = "model_type"
            case text = "text_config"
            case audio = "audio_config"
            case audioToken = "audio_token_id"
            case audioStart = "boa_token_id"
            case audioEnd = "eoa_token_id"
        }
    }

    private struct AudioInput {
        let stack: Gemma4AudioStack
        let feed: SoftTokenFeed
        let mel: Gemma4Mel
        /// Clip marker, start and end tokens.
        let token: Int
        let start: Int
        let end: Int
        let embeddingScale: Float
    }

    // MARK: Building

    init(text: ModelContext, directory: URL) async throws {
        let configData = try Data(contentsOf: directory.appendingPathComponent("config.json"))
        configuration = try JSONDecoder().decode(Configuration.self, from: configData)
        guard let family = Family(rawValue: configuration.modelType) else {
            throw MediaError.unsupported("this model reads text only")
        }
        self.family = family
        self.directory = directory
        quantization = try JSONDecoder().decode(BaseConfiguration.self, from: configData).perLayerQuantization

        let model = try await VLMTypeRegistry.shared.createModel(
            configuration: configData, modelType: configuration.modelType)
        try Self.shareLanguageWeights(from: text.model, with: model)

        let processor: any UserInputProcessor
        switch family {
        case .gemma4:
            processor = Gemma4Processor(
                try Self.decode("processor_config.json", in: directory), tokenizer: text.tokenizer)
        case .qwen35:
            processor = Qwen3VLProcessor(
                try Self.decode("preprocessor_config.json", in: directory), tokenizer: text.tokenizer)
        }
        context = ModelContext(
            configuration: text.configuration, model: model, processor: processor, tokenizer: text.tokenizer)
    }

    private static func decode<T: Decodable>(_ file: String, in directory: URL) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(contentsOf: directory.appendingPathComponent(file)))
    }

    /// Points every language parameter of `model` at the array `text` already holds.
    private static func shareLanguageWeights(from text: any LanguageModel, with model: any LanguageModel) throws {
        let prefix = "language_model."
        let layers = Dictionary(text.leafModules().flattened(), uniquingKeysWith: { first, _ in first })
        quantize(model: model) { path, _ in
            guard path.hasPrefix(prefix), let layer = layers[path] as? any Quantized else { return nil }
            return (layer.groupSize, layer.bits, layer.mode)
        }
        let wanted = Set(model.parameters().flattened().map(\.0).filter { $0.hasPrefix(prefix) })
        let shared = text.parameters().flattened().filter { wanted.contains($0.0) }
        guard shared.count == wanted.count else {
            throw MediaError.unsupported("this model's text weights do not match its image and audio model")
        }
        try model.update(parameters: ModuleParameters.unflattened(shared), verify: [.shapeMismatch])
    }

    /// Lazily mapped tensors under any of `namespaces`, with an optional `model.` scope removed.
    private func tensors(_ namespaces: [String]) throws -> [String: MLXArray] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "safetensors" }
        var found: [String: MLXArray] = [:]
        for file in files {
            for (name, array) in try loadArrays(url: file) {
                let name = name.hasPrefix("model.") ? String(name.dropFirst(6)) : name
                if namespaces.contains(where: { name.hasPrefix($0 + ".") }) { found[name] = array }
            }
        }
        guard !found.isEmpty else { throw MediaError.unsupported("this model was downloaded without \(namespaces[0])") }
        return found
    }

    private func quantizeLayers(of module: Module, for weights: [String: MLXArray]) {
        quantize(model: module) { path, _ in
            weights["\(path).scales"] == nil ? nil : quantization?.quantization(layer: path)?.asTuple
        }
    }

    private func loadVision() throws {
        guard !hasVision else { return }
        let namespaces = ["vision_tower", "embed_vision"]
        let model = context.model
        let weights = try model.sanitize(weights: tensors(namespaces))
        quantizeLayers(of: model, for: weights)
        let wanted = Set(
            model.parameters().flattened().map(\.0).filter { path in
                namespaces.contains { path.hasPrefix($0 + ".") }
            })
        guard wanted == Set(weights.keys) else {
            throw MediaError.unsupported("this model's vision weights are incomplete")
        }
        try model.update(parameters: ModuleParameters.unflattened(weights), verify: [.shapeMismatch])
        eval(Array(weights.values))
        hasVision = true
    }

    private func loadAudio() throws -> AudioInput {
        if let audio { return audio }
        guard family == .gemma4, let config = configuration.audio, let hiddenSize = configuration.text?.hiddenSize,
            let token = configuration.audioToken, let start = configuration.audioStart,
            let end = configuration.audioEnd
        else { throw MediaError.unsupported("this model cannot hear audio") }

        let stack = Gemma4AudioStack(config, textHiddenSize: hiddenSize)
        let weights = try tensors(["audio_tower", "embed_audio"])
        quantizeLayers(of: stack, for: weights)
        // Strict: a tensor left out or left over means the encoder is not the one in the checkpoint.
        try stack.update(parameters: ModuleParameters.unflattened(weights), verify: [.all])
        stack.train(false)
        eval(stack)

        // `Gemma4` has no audio input, so clips enter where the prompt's token ids become embeddings.
        let feed = SoftTokenFeed(token: token)
        let layers = Dictionary(context.model.leafModules().flattened(), uniquingKeysWith: { first, _ in first })
        let tokens = "language_model.model.embed_tokens"
        let perLayer = "language_model.model.embed_tokens_per_layer"
        guard let tokenTable = layers[tokens] as? Embedding, let perLayerTable = layers[perLayer] as? Embedding else {
            throw MediaError.unsupported("this model cannot hear audio")
        }
        let replacements: [(String, Module)] = [
            (tokens, SoftTokenEmbedding(tokenTable, feed: feed)),
            (perLayer, PaddedSoftTokenEmbedding(perLayerTable, token: token)),
        ]
        try context.model.update(modules: ModuleChildren.unflattened(replacements), verify: [])

        let loaded = AudioInput(
            stack: stack, feed: feed, mel: Gemma4Mel(), token: token, start: start, end: end,
            embeddingScale: Float(hiddenSize).squareRoot())
        audio = loaded
        return loaded
    }

    // MARK: Prompt

    /// Encodes the request, runs its prompt and returns an iterator over the answer's tokens.
    func start(_ request: ChatCompletionRequest) async throws -> (tokens: TokenIterator, promptTokens: Int) {
        // The clips are in the KV cache once the iterator exists.
        defer { audio?.feed.clear() }
        let input = try await prepare(request)
        let iterator = try TokenIterator(
            input: input, model: context.model,
            parameters: GenerateParameters(
                maxTokens: request.maxTokens, temperature: Float(request.temperature), topP: Float(request.topP)))
        return (iterator, input.text.tokens.size)
    }

    /// Encodes the request's images and clips and lays out its prompt.
    private func prepare(_ request: ChatCompletionRequest) async throws -> LMInput {
        var images: [UserInput.Image] = []
        var clips: [[Float]] = []
        let messages = try request.messages.map { message -> [String: any Sendable] in
            guard !message.parts.isEmpty else { return ["role": message.role, "content": message.content] }
            let content = try message.parts.map { part -> [String: String] in
                switch part {
                case .text(let text): return ["type": "text", "text": text]
                case .image(.data(let data)):
                    images.append(.ciImage(CIImage(cgImage: try MediaDecoder.image(data))))
                    return ["type": "image"]
                case .audio(.data(let data)):
                    clips.append(try MediaDecoder.audio(data))
                    return ["type": "audio"]
                case .image(.file), .audio(.file):
                    // `MediaAccess.resolve` is the only thing that may read a path.
                    throw MediaError.forbidden("unchecked local file")
                }
            }
            return ["role": message.role, "content": content]
        }

        let audio = clips.isEmpty ? nil : try loadAudio()
        if !images.isEmpty { try loadVision() }

        let input = UserInput(
            messages: messages, images: images,
            // Gemma 4 writes its thoughts into channels that `ThinkFilter` does not know.
            additionalContext: (family == .gemma4 ? false : request.enableThinking).map { ["enable_thinking": $0] })
        var prompt = try await context.processor.prepare(input: input)
        var tokens = prompt.text.tokens.flattened().asArray(Int.self)
        if let audio { tokens = try insert(clips, into: tokens, audio: audio) }
        if let prefill = request.assistantPrefill {
            tokens += context.tokenizer.encode(text: prefill, addSpecialTokens: false)
        }
        prompt = LMInput(
            text: .init(tokens: MLXArray(tokens).expandedDimensions(axis: 0)), image: prompt.image)
        return prompt
    }

    /// Replaces each clip marker with start, one marker per soft token, and end.
    private func insert(_ clips: [[Float]], into tokens: [Int], audio: AudioInput) throws -> [Int] {
        guard tokens.filter({ $0 == audio.token }).count == clips.count else {
            throw MediaError.malformed("text contains a reserved media marker")
        }
        var encoded = clips.map { clip -> MLXArray in
            let (values, frames) = audio.mel.features(clip)
            // The text model multiplies token embeddings by this scale; soft tokens must come out as they are.
            return audio.stack(MLXArray(values, [frames, Gemma4Mel.bins])).asType(.float32) / audio.embeddingScale
        }[...]
        let all = concatenated(Array(encoded), axis: 0)
        eval(all)
        audio.feed.load(all)
        return tokens.flatMap { token -> [Int] in
            guard token == audio.token, let clip = encoded.popFirst() else { return [token] }
            return [audio.start] + Array(repeating: audio.token, count: clip.dim(0)) + [audio.end]
        }
    }
}

/// One answer being generated. Holds its own KV cache; `next()` runs one token on the GPU.
final class MultimodalRun: @unchecked Sendable {
    let promptTokens: Int
    /// When the prompt was done and the first token could be read.
    let ready: CFAbsoluteTime
    private(set) var outputTokens = 0
    private var tokens: TokenIterator
    private var detokenizer: NaiveStreamingDetokenizer
    private var filter = ThinkFilter()
    private let stopTokens: Set<Int>

    init(_ request: ChatCompletionRequest, model: MultimodalModel) async throws {
        (tokens, promptTokens) = try await model.start(request)
        ready = CFAbsoluteTimeGetCurrent()
        detokenizer = NaiveStreamingDetokenizer(tokenizer: model.context.tokenizer)
        stopTokens = MLXEngine.buildStopTokenIds(context: model.context)
    }

    /// The next piece of visible text, possibly empty, or nil at the end.
    func next() -> String? {
        guard let token = tokens.next(), !stopTokens.contains(token) else { return nil }
        outputTokens += 1
        detokenizer.append(token: token)
        return detokenizer.next().map { filter.feed($0) } ?? ""
    }

    /// Text the filter still held back.
    func finish() -> String { filter.finish() }
}

/// Soft tokens waiting to take the place of clip markers, in prompt order. Prefill may run in chunks, so
/// it remembers how many were used.
private final class SoftTokenFeed {
    let token: Int
    private var rows: MLXArray?
    private var used = 0

    init(token: Int) { self.token = token }

    func load(_ rows: MLXArray) {
        self.rows = rows
        used = 0
    }

    func clear() { rows = nil }

    func splice(into embeddings: MLXArray, tokens: MLXArray) -> MLXArray {
        guard let rows, used < rows.dim(0) else { return embeddings }
        let mask = tokens .== token
        let count = mask.sum().item(Int.self)
        guard count > 0 else { return embeddings }
        // The n-th marker of this chunk takes row `used + n`; other positions read a row that is not kept.
        let index = clip(cumsum(mask.flattened().asType(.int32)) - 1 + used, min: 0, max: rows.dim(0) - 1)
        used += count
        return MLX.where(
            mask.expandedDimensions(axis: -1),
            rows[index].reshaped(embeddings.shape).asType(embeddings.dtype), embeddings)
    }
}

/// The token table, with clip markers replaced by what the audio encoder heard.
private final class SoftTokenEmbedding: Embedding {
    private let table: Embedding
    private let feed: SoftTokenFeed

    init(_ table: Embedding, feed: SoftTokenFeed) {
        self.table = table
        self.feed = feed
        super.init(weight: table.weight)
    }

    override func callAsFunction(_ x: MLXArray) -> MLXArray { feed.splice(into: table(x), tokens: x) }
    override func asLinear(_ x: MLXArray) -> MLXArray { table.asLinear(x) }
}

/// The per-layer table, which reads clip markers as padding as the reference does.
private final class PaddedSoftTokenEmbedding: Embedding {
    private let table: Embedding
    private let token: Int

    init(_ table: Embedding, token: Int) {
        self.table = table
        self.token = token
        super.init(weight: table.weight)
    }

    override func callAsFunction(_ x: MLXArray) -> MLXArray {
        table(MLX.where(x .== token, MLXArray.zeros(like: x), x))
    }
}
