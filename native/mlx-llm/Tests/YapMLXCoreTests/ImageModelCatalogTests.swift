import Foundation
import Testing
@testable import YapMLXCore

// MARK: - Catalog

@Test func imageModelCatalogDescribesEveryModel() {
    #expect(LocalImageModelID.allCases.map(\.rawValue) == ["flux2-klein-4b", "z-image-turbo", "flux3-klein", "sensenova-u16"])

    let flux2 = LocalImageModelID.flux2Klein4B
    #expect(flux2.repoID == "mlx-community/FLUX.2-Klein-4B-4bit")
    #expect(flux2.defaultCacheDir.path.hasSuffix("/Library/Application Support/yap/models/flux2-klein-4b-4bit"))
    #expect((flux2.defaultSpokenSteps, flux2.defaultCoverSteps) == (4, 2))
    #expect((flux2.minRecommendedRAMGB, flux2.approxPeakRAMGB) == (8, 5.7))
    #expect(flux2.license == "Apache 2.0")

    let zImage = LocalImageModelID.zImageTurbo
    #expect(zImage.repoID == "mflux-community/z-image-turbo-mflux-q4")
    #expect(zImage.defaultCacheDir.lastPathComponent == "z-image-turbo-mflux-q4")
    #expect((zImage.defaultSpokenSteps, zImage.defaultCoverSteps) == (8, 8))
    #expect((zImage.minRecommendedRAMGB, zImage.approxPeakRAMGB) == (16, 7.4))
    #expect(zImage.license == "Apache 2.0")

    let flux3 = LocalImageModelID.flux3Klein
    #expect(flux3.repoID == "mflux-community/flux-3-image-klein-mflux-q4")
    #expect(flux3.defaultCacheDir.lastPathComponent == "flux3-image-klein-mflux-q4")
    #expect((flux3.defaultSpokenSteps, flux3.defaultCoverSteps) == (4, 4))
    #expect((flux3.minRecommendedRAMGB, flux3.approxPeakRAMGB) == (16, 6.5))
    #expect(flux3.license == "BFL License")

    let senseNova = LocalImageModelID.senseNovaU16
    #expect(senseNova.displayName == "SenseNova U1.6 8B")
    #expect(senseNova.repoID == "mlx-community/SenseNova-U1.6-8B-MoT-4step-4bit")
    #expect(senseNova.revision == "64825c92b126173b3ca5f71541242f4b67b5ad6f")
    #expect(senseNova.defaultCacheDir.lastPathComponent == "sensenova-u16-8b-4bit")
    #expect((senseNova.defaultSpokenSteps, senseNova.defaultCoverSteps) == (4, 4))
    #expect((senseNova.minRecommendedRAMGB, senseNova.approxPeakRAMGB) == (24, 10.9))
    #expect((senseNova.license, senseNova.licenseIdentifier) == ("Apache 2.0", "Apache-2.0"))

    for model in LocalImageModelID.allCases {
        // Only the biggest one needs a warning before anybody downloads it.
        #expect(model.showsSizeWarning == (model == .senseNovaU16))
        #expect(CLIOptions.isValidRepoID(model.repoID))
        #expect(model.defaultCoverSteps <= Flux2ImageDefaults.maxSteps)
        #expect(model.defaultSpokenSteps <= Flux2ImageDefaults.maxSteps)
    }
}

/// Totals of the files as Hugging Face listed them on 2026-12-28.
@Test func imageModelComponentsAddUpToTheRepositories() {
    #expect(LocalImageModelID.flux2Klein4B.expectedTotalBytes == Flux2BundlePaths.expectedTotalBytes)
    #expect(LocalImageModelID.zImageTurbo.expectedTotalBytes == 5_902_983_962)
    #expect(LocalImageModelID.flux3Klein.expectedTotalBytes == 5_333_799_732)
    #expect(LocalImageModelID.senseNovaU16.expectedTotalBytes == 11_780_503_884)
    let flat = LocalImageModelID.senseNovaU16.requiredComponents.map(\.relativePath)
    #expect(flat.contains("tokenizer.json") && flat.contains("config.json"))
    #expect(flat.filter { $0.hasSuffix(".safetensors") }.count == 3)
    #expect(flat.allSatisfy { !$0.contains("/") })
    let root = URL(fileURLWithPath: "/tmp/sensenova", isDirectory: true)
    #expect(ImageModelPaths(model: .senseNovaU16, root: root).tokenizerDir == root)

    for model in LocalImageModelID.allCases where model != .senseNovaU16 {
        let files = model.requiredComponents.map(\.relativePath)
        #expect(Set(files).count == files.count)
        #expect(files.contains("\(model.tokenizerFolderName)/tokenizer.json"))
        #expect(files.contains("\(model.tokenizerFolderName)/tokenizer_config.json"))
        for part in ["text_encoder", "transformer", "vae"] {
            #expect(files.contains("\(part)/0.safetensors"))
        }
    }
}

@Test func imageModelPathsKnowACompleteFolder() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("yap-image-paths-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let paths = ImageModelPaths(model: .flux3Klein, root: root)
    #expect(!paths.isCachedLocally())

    for spec in LocalImageModelID.flux3Klein.requiredComponents {
        let url = root.appendingPathComponent(spec.relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(FileManager.default.createFile(atPath: url.path, contents: Data([1])))
        // Sparse, so the test needs no space.
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(spec.expectedBytes))
        try handle.close()
    }
    #expect(paths.isCachedLocally())
    #expect(paths.tokenizerDir.lastPathComponent == "text_encoder")
    #expect(paths.cachedSizeBytes() == LocalImageModelID.flux3Klein.expectedTotalBytes)
    let status = try #require(JSONSerialization.jsonObject(with: paths.status().jsonData) as? [String: Any])
    #expect(status["id"] as? String == "flux3-klein")
    #expect(status["cached"] as? Bool == true)
    // The files of one model never pass for another.
    #expect(!ImageModelPaths(model: .zImageTurbo, root: root).isCachedLocally())

    try Data("stub".utf8).write(to: root.appendingPathComponent("transformer/1.safetensors"))
    #expect(!paths.isCachedLocally())
    try paths.deleteCache()
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

// MARK: - CLI and requests

@Test func cliPicksTheImageModelAndItsDefaults() throws {
    let plain = try CLIOptions.parse(["--image-status"])
    #expect(plain.imageModel == .flux2Klein4B)
    #expect(plain.imageCacheDir == Flux2BundlePaths.defaultCacheDir)
    #expect(plain.imageSteps == 2)

    for model in LocalImageModelID.allCases {
        let options = try CLIOptions.parse(["--serve-image", "--image-model", model.rawValue])
        #expect(options.imageModel == model)
        #expect(options.imageCacheDir == model.defaultCacheDir)
        #expect(options.imageSteps == model.defaultCoverSteps)
    }

    // An explicit folder or step count wins, whichever flag comes first.
    let folderFirst = try CLIOptions.parse(["--download-image", "--image-cache-dir", "/tmp/weights", "--image-model=z-image-turbo"])
    #expect(folderFirst.imageCacheDir.path == "/tmp/weights")
    let steps = try CLIOptions.parse(["--generate-image", "stone", "--steps", "3", "--image-model", "z-image-turbo"])
    #expect(steps.imageSteps == 3)

    #expect(throws: CLIOptions.ParseError.invalidValue("--image-model", "z-image")) {
        _ = try CLIOptions.parse(["--image-status", "--image-model", "z-image"])
    }
    #expect(throws: CLIOptions.ParseError.missingValue("--image-model")) {
        _ = try CLIOptions.parse(["--image-status", "--image-model"])
    }
}

@Test func imageRequestsTakeTheDefaultsOfTheServedModel() throws {
    let body = Data(#"{"prompt":"a stone cube"}"#.utf8)
    #expect(try ImageGenerationRequest.decode(body).modelID == .flux2Klein4B)
    #expect(try ImageGenerationRequest.decode(body).steps == 2)
    #expect(try ImageGenerationRequest.decode(body, model: .zImageTurbo).modelID == .zImageTurbo)
    #expect(try ImageGenerationRequest.decode(body, model: .zImageTurbo).steps == 8)
    #expect(try ImageServeRequest.decodeLine(#"{"prompt":"a cube","output":"/tmp/a.png"}"#, model: .flux3Klein).steps == 4)

    let named = Data(#"{"prompt":"a stone cube","model":"z-image-turbo"}"#.utf8)
    #expect(try ImageGenerationRequest.decode(named, model: .zImageTurbo).modelID == .zImageTurbo)
    #expect(throws: ImageGenerationRequest.DecodeError.self) { _ = try ImageGenerationRequest.decode(named) }
    // Any other name was ignored before there was a choice, and still is.
    #expect(try ImageGenerationRequest.decode(Data(#"{"prompt":"a cube","model":"dall-e-3"}"#.utf8)).modelID == .flux2Klein4B)
}

// MARK: - Schedulers (values printed by mflux 0.25.0)

private func expectClose(_ values: [Float], _ expected: [Float], _ tolerance: Float = 2e-6) {
    #expect(values.count == expected.count)
    for (value, wanted) in zip(values, expected) {
        #expect(abs(value - wanted) <= tolerance, "\(value) is not \(wanted)")
    }
}

@Test func zImageSchedulerMatchesMflux() {
    let square = ZImageScheduler.buildSchedule(width: 512, height: 512, steps: 8)
    expectClose(square.sigmas, [
        1.0, 0.929295003414154, 0.8492348194122314, 0.7578311562538147, 0.652489423751831, 0.5297583937644958,
        0.38494473695755005, 0.21149955689907074, 0.0,
    ])
    #expect(square.timesteps.count == 8)
    expectClose(square.timesteps, square.sigmas.dropLast().map { 1 - $0 }, 0)
    expectClose(ZImageScheduler.buildSchedule(width: 768, height: 384, steps: 8).sigmas, [
        1.0, 0.9307054877281189, 0.851987898349762, 0.7617852091789246, 0.6573858857154846, 0.5351521372795105,
        0.39008721709251404, 0.21513542532920837, 0.0,
    ])
    expectClose(ZImageScheduler.buildSchedule(width: 1024, height: 1024, steps: 8).sigmas, [
        1.0, 0.956723690032959, 0.9045307636260986, 0.8403487801551819, 0.75951087474823, 0.654566764831543,
        0.5128441452980042, 0.31090107560157776, 0.0,
    ])
    expectClose(ZImageScheduler.buildSchedule(width: 512, height: 512, steps: 4).sigmas, [
        1.0, 0.8492347002029419, 0.652489423751831, 0.38494473695755005, 0.0,
    ])
    expectClose(ZImageScheduler.buildSchedule(width: 512, height: 512, steps: 1).sigmas, [1, 0], 0)
}

@Test func flux3FlowMapSchedulerMatchesMflux() {
    expectClose(Flux3FlowMapScheduler.timesteps(steps: 4), [
        1.0, 0.954107403755188, 0.873896598815918, 0.6978851556777954, 0.0,
    ])
    expectClose(Flux3FlowMapScheduler.timesteps(steps: 8), [
        1.0, 0.9798020720481873, 0.954107403755188, 0.920318603515625, 0.873896598815918, 0.8061264157295227,
        0.6978851556777954, 0.4974874258041382, 0.0,
    ])
    expectClose(Flux3FlowMapScheduler.timesteps(steps: 1), [1, 0], 0)
}

// MARK: - Prompt framing and tensor names

@Test func qwen3FramingFollowsEachModel() {
    let words: [Int32] = Array(1...63)

    let flux2 = Qwen3PromptEncoding.flux2.frame(promptIDs: words)
    #expect(flux2.ids.count == 512)
    #expect(Array(flux2.ids[..<3]) == [151_644, 872, 198])
    #expect(Array(flux2.ids[66..<76]) == [151_645, 198, 151_644, 77091, 198, 151_667, 271, 151_668, 271, 151_643])
    #expect(flux2.mask.reduce(0, +) == 75)
    #expect(flux2.positions == Array(0..<512))
    #expect(Qwen3PromptEncoding.flux2.activeLayerCount == 27)

    // Z-Image leaves the thinking block open and has no padding.
    let zImage = Qwen3PromptEncoding.zImage.frame(promptIDs: words)
    #expect(zImage.ids.count == 71)
    #expect(Array(zImage.ids.suffix(5)) == [151_645, 198, 151_644, 77091, 198])
    #expect(zImage.mask.allSatisfy { $0 == 1 })
    #expect(Qwen3PromptEncoding.zImage.frame(promptIDs: Array(repeating: 7, count: 900)).ids.count == 512)
    #expect(Qwen3PromptEncoding.zImage.activeLayerCount == 35)

    // FLUX.3 pads to a multiple of 80, with every padding token at position 1.
    let flux3 = Qwen3PromptEncoding.flux3.frame(promptIDs: words)
    #expect(flux3.ids.count == 80)
    #expect(flux3.mask.reduce(0, +) == 71)
    #expect(Array(flux3.positions[69...]) == [69, 70] + Array(repeating: 1, count: 9))
    #expect(Qwen3PromptEncoding.flux3.frame(promptIDs: Array(repeating: 7, count: 72)).ids.count == 80)
    #expect(Qwen3PromptEncoding.flux3.frame(promptIDs: Array(repeating: 7, count: 73)).ids.count == 160)
    #expect(Qwen3PromptEncoding.flux3.frame(promptIDs: Array(repeating: 7, count: 9000)).ids.count == 4096)
    #expect(Qwen3PromptEncoding.flux3.activeLayerCount == 32)
    #expect(Qwen3PromptEncoding.flux3.embeddingWidth == 20_480)
}

@Test func imageWeightNamesMapOntoTheModules() {
    #expect(ZImageWeightKeys.transformer("all_x_embedder.2-1.scales") == "x_embedder.scales")
    #expect(ZImageWeightKeys.transformer("all_final_layer.2-1.adaLN_modulation.0.bias") == "final_layer.adaLN_modulation.bias")
    #expect(ZImageWeightKeys.transformer("cap_embedder.0.weight") == "cap_norm.weight")
    #expect(ZImageWeightKeys.transformer("cap_embedder.1.bias") == "cap_proj.bias")
    #expect(ZImageWeightKeys.transformer("layers.29.attention.to_out.0.weight") == "layers.29.attention.to_out.weight")
    #expect(ZImageWeightKeys.transformer("layers.0.attention_norm1.weight") == "layers.0.attention_norm1.weight")
    #expect(ZImageWeightKeys.vae("encoder.conv_in.conv2d.weight") == nil)
    #expect(ZImageWeightKeys.vae("decoder.conv_norm_out.norm.bias") == "decoder.conv_norm_out.bias")
    #expect(ZImageWeightKeys.vae("decoder.up_blocks.0.upsamplers.0.conv.weight") == "decoder.up_blocks.0.upsamplers.0.conv.weight")

    #expect(Flux3WeightKeys.transformer("mode_blocks.image.4.ff.linear_in.weight") == "image_mode_blocks.4.ff.linear_in.weight")
    #expect(Flux3WeightKeys.transformer("txt_mode_blocks.0.attn.to_q.weight") == "txt_mode_blocks.0.attn.to_q.weight")
    #expect(Flux3WeightKeys.transformer("single_stream_modulations.txt.linear.biases") == "single_text_modulation.linear.biases")
    for name in ["mode_blocks.image_cond.0.attn.to_q.weight", "x_embedders.image_cond.weight",
                 "early_stream_modulations.image_cond.linear.scales"] {
        #expect(Flux3WeightKeys.transformer(name) == nil)
    }
}

@Test func flux3RotaryTableCountsImageRowsInHalves() {
    let ids = Flux3RoPE.imageIDs(height: 2, width: 3)
    #expect(ids.count == 6)
    #expect(ids[5] == [0, 0.5, 1, 0])
    #expect(Flux3RoPE.textIDs(count: 3)[2] == [0, 0, 0, 2])

    let table = Flux3RoPE.table([ids[5]])
    #expect(table.cos.count == 64)
    // Time stands still; the first frequency of every axis is 1.
    #expect(table.cos[0] == 1 && table.sin[0] == 0)
    #expect(table.sin[16] == Float(sin(0.5)))
    #expect(table.sin[32] == Float(sin(1.0)))
    #expect(table.cos[33] == Float(cos(pow(10_000, -2.0 / 32))))
}
