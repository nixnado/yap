import Foundation

// MARK: - Image Model Catalog

/// Every local image model `yap-mlx` can run. Raw values are shared with `yap-helper`
/// (`LocalImageModelChoice`) and the `--image-model` flag, so never rename one.
///
/// To add a model: add a case, fill in the switches below, write an `ImagePipeline` for it in
/// `Sources/yap-mlx/ImageGen`, and list it in `ImagePipelines`.
public enum LocalImageModelID: String, CaseIterable, Codable, Identifiable, Sendable {
    case flux2Klein4B = "flux2-klein-4b"
    case zImageTurbo = "z-image-turbo"
    case flux3Klein = "flux3-klein"
    case senseNovaU16 = "sensenova-u16"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .flux2Klein4B: return "FLUX.2-Klein-4B"
        case .zImageTurbo: return "Z-Image-Turbo"
        case .flux3Klein: return "FLUX.3-Image-Klein"
        case .senseNovaU16: return "SenseNova U1.6 8B"
        }
    }

    public var repoID: String {
        switch self {
        case .flux2Klein4B: return Flux2BundlePaths.defaultRepoID
        case .zImageTurbo: return "mflux-community/z-image-turbo-mflux-q4"
        case .flux3Klein: return "mflux-community/flux-3-image-klein-mflux-q4"
        case .senseNovaU16: return "mlx-community/SenseNova-U1.6-8B-MoT-4step-4bit"
        }
    }

    /// The Hugging Face revision to download. Other conversions than FLUX.2 are pinned to the commit whose
    /// tensor names, shapes and file sizes this code was written against.
    public var revision: String {
        switch self {
        case .flux2Klein4B: return "main"
        case .zImageTurbo: return "f427e257d8e6ffa03edd4d9ac554a05809da456c"
        case .flux3Klein: return "79c0034de040c460e9685bf0127f40af042a2abe"
        case .senseNovaU16: return "64825c92b126173b3ca5f71541242f4b67b5ad6f"
        }
    }

    /// Short license label for people.
    public var license: String {
        switch self {
        case .flux2Klein4B, .zImageTurbo, .senseNovaU16: return "Apache 2.0"
        case .flux3Klein: return "BFL License"
        }
    }

    /// License identifier as the model's repository states it (reported in status JSON).
    public var licenseIdentifier: String {
        switch self {
        case .flux2Klein4B: return Flux2BundlePaths.license
        case .zImageTurbo, .senseNovaU16: return "Apache-2.0"
        case .flux3Klein: return "flux-3-image-klein-license"
        }
    }

    /// Folder under `~/Library/Application Support/yap/models/`.
    public var cacheFolderName: String {
        switch self {
        case .flux2Klein4B: return "flux2-klein-4b-4bit"
        case .zImageTurbo: return "z-image-turbo-mflux-q4"
        case .flux3Klein: return "flux3-image-klein-mflux-q4"
        case .senseNovaU16: return "sensenova-u16-8b-4bit"
        }
    }

    public var defaultCacheDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/yap/models", isDirectory: true)
            .appendingPathComponent(cacheFolderName, isDirectory: true)
    }

    /// Steps for a picture somebody asked for and waits for.
    public var defaultSpokenSteps: Int {
        switch self {
        case .flux2Klein4B, .flux3Klein, .senseNovaU16: return 4
        case .zImageTurbo: return 8
        }
    }

    /// Steps for album covers, and wherever no step count is given.
    public var defaultCoverSteps: Int {
        switch self {
        case .flux2Klein4B: return 2
        case .zImageTurbo: return 8
        case .flux3Klein, .senseNovaU16: return 4
        }
    }

    public var minRecommendedRAMGB: Int {
        switch self {
        case .flux2Klein4B: return 8
        case .zImageTurbo, .flux3Klein: return 16
        case .senseNovaU16: return 24
        }
    }

    public var approxPeakRAMGB: Double {
        switch self {
        case .flux2Klein4B: return 5.7
        case .zImageTurbo: return 7.4
        case .flux3Klein: return 6.5
        case .senseNovaU16: return 10.9
        }
    }

    /// True for models whose download or memory use needs a clear warning before anybody picks them.
    public var showsSizeWarning: Bool {
        switch self {
        case .flux2Klein4B, .zImageTurbo, .flux3Klein: return false
        case .senseNovaU16: return true
        }
    }

    /// Folder of the bundle that holds `tokenizer.json`; empty for a model that keeps all files in one.
    public var tokenizerFolderName: String {
        switch self {
        case .flux2Klein4B, .zImageTurbo: return "tokenizer"
        case .flux3Klein: return "text_encoder"
        case .senseNovaU16: return ""
        }
    }

    /// Every file the model needs, with its exact size on Hugging Face at `revision`.
    public var requiredComponents: [Flux2BundlePaths.ComponentSpec] {
        switch self {
        case .flux2Klein4B:
            return Flux2BundlePaths.requiredComponents
        case .zImageTurbo:
            return [
                .init(relativePath: "tokenizer/tokenizer.json", expectedBytes: 11_422_650),
                .init(relativePath: "tokenizer/tokenizer_config.json", expectedBytes: 692),
                .init(relativePath: "tokenizer/chat_template.jinja", expectedBytes: 4_168),
                .init(relativePath: "text_encoder/0.safetensors", expectedBytes: 2_135_435_241),
                .init(relativePath: "text_encoder/1.safetensors", expectedBytes: 127_582_075),
                .init(relativePath: "text_encoder/model.safetensors.index.json", expectedBytes: 51_332),
                .init(relativePath: "transformer/0.safetensors", expectedBytes: 2_140_225_820),
                .init(relativePath: "transformer/1.safetensors", expectedBytes: 1_323_528_823),
                .init(relativePath: "transformer/model.safetensors.index.json", expectedBytes: 61_606),
                .init(relativePath: "vae/0.safetensors", expectedBytes: 164_654_177),
                .init(relativePath: "vae/model.safetensors.index.json", expectedBytes: 17_378),
            ]
        case .flux3Klein:
            return [
                .init(relativePath: "text_encoder/tokenizer.json", expectedBytes: 11_422_650),
                .init(relativePath: "text_encoder/tokenizer_config.json", expectedBytes: 692),
                .init(relativePath: "text_encoder/chat_template.jinja", expectedBytes: 5_292),
                .init(relativePath: "text_encoder/0.safetensors", expectedBytes: 2_035_881_396),
                .init(relativePath: "text_encoder/model.safetensors.index.json", expectedBytes: 45_636),
                .init(relativePath: "transformer/0.safetensors", expectedBytes: 2_144_245_413),
                .init(relativePath: "transformer/1.safetensors", expectedBytes: 977_011_458),
                .init(relativePath: "transformer/model.safetensors.index.json", expectedBytes: 61_760),
                .init(relativePath: "vae/0.safetensors", expectedBytes: 165_107_888),
                .init(relativePath: "vae/model.safetensors.index.json", expectedBytes: 17_547),
            ]
        case .senseNovaU16:
            return [
                .init(relativePath: "config.json", expectedBytes: 2_938),
                .init(relativePath: "tokenizer.json", expectedBytes: 11_468_583),
                .init(relativePath: "tokenizer_config.json", expectedBytes: 63_546),
                .init(relativePath: "model.safetensors.index.json", expectedBytes: 217_503),
                .init(relativePath: "model-00001-of-00003.safetensors", expectedBytes: 5_365_433_345),
                .init(relativePath: "model-00002-of-00003.safetensors", expectedBytes: 5_367_635_384),
                .init(relativePath: "model-00003-of-00003.safetensors", expectedBytes: 1_035_682_585),
            ]
        }
    }

    public var expectedTotalBytes: Int64 {
        requiredComponents.reduce(0) { $0 + $1.expectedBytes }
    }

    /// Where `mflux` and `hf download` keep snapshots of this model.
    public func huggingFaceSnapshotsRoot(fileManager: FileManager = .default) -> URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub", isDirectory: true)
            .appendingPathComponent("models--" + repoID.replacingOccurrences(of: "/", with: "--"), isDirectory: true)
            .appendingPathComponent("snapshots", isDirectory: true)
    }

    /// A complete snapshot in the Hugging Face Hub cache, when somebody already downloaded one there.
    public func existingHuggingFaceSnapshot(fileManager: FileManager = .default) -> URL? {
        guard let entries = try? fileManager.contentsOfDirectory(
            at: huggingFaceSnapshotsRoot(fileManager: fileManager),
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        return entries.first { ImageModelPaths(model: self, root: $0).isCachedLocally(fileManager: fileManager) }
    }
}

// MARK: - On-Disk Layout

/// One model's files on disk: `root` is alo's own folder for it, a Hub snapshot, or a folder given on
/// the command line.
public struct ImageModelPaths: Equatable, Sendable {
    public let model: LocalImageModelID
    public let root: URL

    public init(model: LocalImageModelID, root: URL? = nil) {
        self.model = model
        self.root = root ?? model.defaultCacheDir
    }

    public var tokenizerDir: URL {
        let folder = model.tokenizerFolderName
        return folder.isEmpty ? root : root.appendingPathComponent(folder, isDirectory: true)
    }
    public var textEncoderDir: URL { root.appendingPathComponent("text_encoder", isDirectory: true) }
    public var transformerDir: URL { root.appendingPathComponent("transformer", isDirectory: true) }
    public var vaeDir: URL { root.appendingPathComponent("vae", isDirectory: true) }

    /// `root` when it is complete, else a complete Hub snapshot when `allowHuggingFaceFallback` is true.
    public func resolvedRoot(allowHuggingFaceFallback: Bool = true, fileManager: FileManager = .default) -> URL? {
        if isCachedLocally(fileManager: fileManager) { return root }
        return allowHuggingFaceFallback ? model.existingHuggingFaceSnapshot(fileManager: fileManager) : nil
    }

    /// True only when `root` itself contains all required files (resolving HF Hub symlinks).
    public func isCachedLocally(fileManager: FileManager = .default) -> Bool {
        model.requiredComponents.allSatisfy { spec in
            guard let size = Self.fileSize(root.appendingPathComponent(spec.relativePath), fileManager) else { return false }
            // Reject truncated safetensors files (< 1 MB).
            return size > 0 && !(spec.relativePath.hasSuffix(".safetensors") && size < 1_000_000)
        }
    }

    /// True when weights are ready either in `root` or in the standard HF Hub cache.
    public func isCached(allowHuggingFaceFallback: Bool = true, fileManager: FileManager = .default) -> Bool {
        resolvedRoot(allowHuggingFaceFallback: allowHuggingFaceFallback, fileManager: fileManager) != nil
    }

    public func cachedSizeBytes(allowHuggingFaceFallback: Bool = true, fileManager: FileManager = .default) -> Int64 {
        let base = resolvedRoot(allowHuggingFaceFallback: allowHuggingFaceFallback, fileManager: fileManager) ?? root
        return model.requiredComponents.reduce(0) {
            $0 + (Self.fileSize(base.appendingPathComponent($1.relativePath), fileManager) ?? 0)
        }
    }

    public func status(allowHuggingFaceFallback: Bool = true, fileManager: FileManager = .default) -> ImageModelStatus {
        let resolved = resolvedRoot(allowHuggingFaceFallback: allowHuggingFaceFallback, fileManager: fileManager)
        return ImageModelStatus(
            modelID: model,
            model: model.repoID,
            license: model.licenseIdentifier,
            cached: resolved != nil,
            sizeBytes: cachedSizeBytes(allowHuggingFaceFallback: allowHuggingFaceFallback, fileManager: fileManager),
            expectedBytes: model.expectedTotalBytes,
            cacheDir: (resolved ?? root).path)
    }

    public func deleteCache(fileManager: FileManager = .default) throws {
        if fileManager.fileExists(atPath: root.path) {
            try fileManager.removeItem(at: root)
        }
    }

    private static func fileSize(_ url: URL, _ fileManager: FileManager) -> Int64? {
        let attributes = try? fileManager.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        return (attributes?[.size] as? NSNumber)?.int64Value
    }
}
