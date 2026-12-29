import Foundation

/// The local image models people can pick in Settings → Models. Mirrors `LocalImageModelID` in
/// `native/mlx-llm`: the raw values are what `yap-mlx --image-model` takes, so never rename one.
enum LocalImageModelChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case flux2Klein4B = "flux2-klein-4b"
    case zImageTurbo = "z-image-turbo"
    case flux3Klein = "flux3-klein"
    case senseNovaU16 = "sensenova-u16"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .flux2Klein4B: return "FLUX.2-Klein-4B"
        case .zImageTurbo: return "Z-Image-Turbo"
        case .flux3Klein: return "FLUX.3-Image-Klein"
        case .senseNovaU16: return "SenseNova U1.6 8B"
        }
    }

    /// For tight places such as the Speak-an-Image pill.
    var shortName: String {
        switch self {
        case .flux2Klein4B: return "FLUX.2-Klein"
        case .zImageTurbo: return "Z-Image-Turbo"
        case .flux3Klein: return "FLUX.3-Klein"
        case .senseNovaU16: return "SenseNova U1.6"
        }
    }

    var summary: String {
        switch self {
        case .flux2Klein4B: return "The quickest: album covers in 2 steps, spoken pictures in 4."
        case .zImageTurbo: return "Photographic detail. Takes 8 steps, so every picture needs more time."
        case .flux3Klein: return "Black Forest Labs' newer small model, in 4 steps. Works best with full scene descriptions."
        case .senseNovaU16: return "By far the largest. Draws pixels directly, with no separate decoder, in 4 steps."
        }
    }

    var repoID: String {
        switch self {
        case .flux2Klein4B: return "mlx-community/FLUX.2-Klein-4B-4bit"
        case .zImageTurbo: return "mflux-community/z-image-turbo-mflux-q4"
        case .flux3Klein: return "mflux-community/flux-3-image-klein-mflux-q4"
        case .senseNovaU16: return "mlx-community/SenseNova-U1.6-8B-MoT-4step-4bit"
        }
    }

    var licenseBadge: String {
        switch self {
        case .flux2Klein4B, .zImageTurbo, .senseNovaU16: return "Apache 2.0"
        case .flux3Klein: return "BFL License"
        }
    }

    /// Terms to know before downloading, for models that are not under an open license.
    var licenseNote: (text: String, url: URL)? {
        switch self {
        case .flux2Klein4B, .zImageTurbo, .senseNovaU16:
            return nil
        case .flux3Klein:
            return (
                "Not open source. Commercial use is limited.",
                URL(string: "https://huggingface.co/black-forest-labs/flux-3-image-klein")!)
        }
    }

    var approxDownloadGB: Double {
        switch self {
        case .flux2Klein4B: return 4.6
        case .zImageTurbo: return 5.9
        case .flux3Klein: return 5.3
        case .senseNovaU16: return 11.8
        }
    }

    /// Approximate peak unified memory while drawing, in GB.
    var approxPeakRAMGB: Double {
        switch self {
        case .flux2Klein4B: return 5.7
        case .zImageTurbo: return 7.4
        case .flux3Klein: return 6.5
        case .senseNovaU16: return 10.9
        }
    }

    /// Smallest Mac (GB of unified memory) this model is comfortable on.
    var minRecommendedRAMGB: Int {
        switch self {
        case .flux2Klein4B: return 8
        case .zImageTurbo, .flux3Klein: return 16
        case .senseNovaU16: return 24
        }
    }

    /// True for models whose download or memory use needs a clear warning before anybody picks them.
    var showsSizeWarning: Bool {
        switch self {
        case .flux2Klein4B, .zImageTurbo, .flux3Klein: return false
        case .senseNovaU16: return true
        }
    }

    var downloadSizeLabel: String { LocalLLMChoiceRow.ramText(approxDownloadGB) }

    /// Shown when `showsSizeWarning` is set or the model doesn't fit this Mac.
    var sizeWarningText: String {
        "\(downloadSizeLabel) download, and about \(LocalLLMChoiceRow.ramText(approxPeakRAMGB)) of memory while it draws. "
            + "Best with \(minRecommendedRAMGB) GB of memory or more."
    }

    /// Steps for a picture somebody asked for and waits for.
    var defaultSpokenSteps: Int {
        switch self {
        case .flux2Klein4B, .flux3Klein, .senseNovaU16: return 4
        case .zImageTurbo: return 8
        }
    }

    /// Steps for album covers, and wherever no step count is given.
    var defaultCoverSteps: Int {
        switch self {
        case .flux2Klein4B: return 2
        case .zImageTurbo: return 8
        case .flux3Klein, .senseNovaU16: return 4
        }
    }

    func fits(physicalMemory: UInt64) -> Bool {
        LocalLLMModelChoice.gigabytes(physicalMemory) >= minRecommendedRAMGB
    }

    // MARK: Files

    /// Folder under `~/Library/Application Support/yap/models/`.
    var cacheFolderName: String {
        switch self {
        case .flux2Klein4B: return "flux2-klein-4b-4bit"
        case .zImageTurbo: return "z-image-turbo-mflux-q4"
        case .flux3Klein: return "flux3-image-klein-mflux-q4"
        case .senseNovaU16: return "sensenova-u16-8b-4bit"
        }
    }

    var cacheDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/yap/models", isDirectory: true)
            .appendingPathComponent(cacheFolderName, isDirectory: true)
    }

    /// Files that must be there for the model to run. `yap-mlx` knows the complete list and the exact sizes.
    var requiredRelativeFiles: [String] {
        let weights = ["text_encoder/0.safetensors", "transformer/0.safetensors", "transformer/1.safetensors", "vae/0.safetensors"]
        switch self {
        case .flux2Klein4B, .zImageTurbo:
            return ["tokenizer/tokenizer.json", "tokenizer/tokenizer_config.json", "text_encoder/1.safetensors"] + weights
        case .flux3Klein:
            return ["text_encoder/tokenizer.json", "text_encoder/tokenizer_config.json"] + weights
        case .senseNovaU16:
            return ["config.json", "tokenizer.json", "tokenizer_config.json"]
                + (1...3).map { "model-0000\($0)-of-00003.safetensors" }
        }
    }
}
