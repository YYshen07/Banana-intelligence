// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "BananaCore",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "BananaCore", targets: ["BananaCore"]),
        .library(name: "BananaMLX", targets: ["BananaMLX"]),
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMinor(from: "3.33.0")),
        .package(url: "https://github.com/huggingface/swift-huggingface", from: "0.9.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.3.0"),
    ],
    targets: [
        // Pure logic: engines protocol, OpenAI client, router, prompt, config, bridge, OCR.
        .target(name: "BananaCore"),
        // Local MLX engine. Kept separate so the sandboxed Safari appex never links MLX.
        .target(
            name: "BananaMLX",
            dependencies: [
                "BananaCore",
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "MLXFoundationModels", package: "mlx-swift-lm"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ]
        ),
        .testTarget(name: "BananaCoreTests", dependencies: ["BananaCore", "BananaMLX"]),
    ]
)
