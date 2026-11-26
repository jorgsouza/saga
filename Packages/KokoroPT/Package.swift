// swift-tools-version: 5.9
// Kokoro (voz neural) em português do Brasil, no próprio aparelho:
// espeak-ng 1.52 para os fonemas + ONNX Runtime 1.32 para o modelo. Só iOS (o binário do ONNX Runtime é iOS).
import PackageDescription

let package = Package(
    name: "KokoroPT",
    platforms: [.iOS(.v17)],
    products: [.library(name: "KokoroPT", targets: ["KokoroPT"])],
    targets: [
        // Gerados por scripts/build-espeak.sh e scripts/build-ort.sh
        .binaryTarget(name: "CESpeakNG", path: "Frameworks/ESpeakNG.xcframework"),
        .binaryTarget(name: "ONNXRuntime", path: "Frameworks/ONNXRuntime.xcframework"),
        .target(
            name: "KokoroPT",
            dependencies: ["CESpeakNG", "ONNXRuntime"],
            // O ONNX Runtime estático (versão do NuGet) também usa sqlite, zlib e Network do sistema.
            linkerSettings: [.linkedLibrary("c++"), .linkedLibrary("sqlite3"), .linkedLibrary("z"),
                             .linkedFramework("CoreML"), .linkedFramework("Network")]
        ),
        .testTarget(name: "KokoroPTTests", dependencies: ["KokoroPT"], resources: [.copy("Fixtures")]),
    ]
)
