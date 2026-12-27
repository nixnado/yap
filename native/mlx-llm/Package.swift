// swift-tools-version: 6.3
//
// Standalone on-device MLX language model helper for Yap (`yap-mlx`).
//
// Kept deliberately separate from `native/Package.swift` (`yap-helper`): MLX needs Metal shader
// compilation via `xcodebuild`, while `yap-helper` builds fast with plain `swift build`. Editing
// Yap's UI never recompiles mlx-c / mlx-swift-lm, and when idle `yap-mlx` exits so every byte of
// unified GPU memory goes back to macOS.
import PackageDescription

let package = Package(
    name: "yap-mlx",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "yap-mlx", targets: ["yap-mlx"])
    ],
    dependencies: [
        // 3.33.0 needs mlx-swift 0.33.x, whose manifest is tools 6.3: this package needs Xcode 26.4
        // (Swift 6.3) or later. `native/Package.swift` is separate and still builds with Xcode 26.3.
        // The default `FoundationModelsIntegration` trait is off: only an adapter Yap never links uses it.
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "3.33.0", traits: []),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.3.0"),
    ],
    targets: [
        // Pure-Swift loopback HTTP server, OpenAI request/response shapes, SSE framing, and CLI
        // parsing. No MLX dependency, so `swift test` exercises it without Metal.
        .target(
            name: "YapMLXCore",
            path: "Sources/YapMLXCore"
        ),
        .executableTarget(
            name: "yap-mlx",
            dependencies: [
                "YapMLXCore",
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXVLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ],
            path: "Sources/yap-mlx"
        ),
        .testTarget(
            name: "YapMLXCoreTests",
            dependencies: ["YapMLXCore"],
            path: "Tests/YapMLXCoreTests"
        ),
    ]
)
