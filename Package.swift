// swift-tools-version: 6.0
// Minimum: a native macOS app with one local model (downloaded on first launch) and Sparkle updates.
// llama.cpp and whisper.cpp are compiled as static libraries (scripts/build-engines.sh)
// and linked straight into the app binary.
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let vendor = "\(root)/Vendor"
let includes = [
    "\(vendor)/llama.cpp/include",
    "\(vendor)/llama.cpp/ggml/include",
    "\(vendor)/whisper.cpp/include",
]
let libDirs = [
    "\(vendor)/llama.cpp/build/src",
    "\(vendor)/llama.cpp/build/ggml/src",
    "\(vendor)/llama.cpp/build/ggml/src/ggml-metal",
    "\(vendor)/llama.cpp/build/ggml/src/ggml-blas",
    "\(vendor)/whisper.cpp/build/src",
]
let libs = ["whisper", "llama", "ggml", "ggml-cpu", "ggml-metal", "ggml-blas", "ggml-base"]

let package = Package(
    name: "Minimum",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .target(
            name: "CEngine",
            path: "Sources/CEngine",
            cxxSettings: [.unsafeFlags(includes.flatMap { ["-I", $0] } + ["-std=c++17", "-O3"])],
            linkerSettings: [
                .unsafeFlags(libDirs.map { "-L\($0)" } + libs.map { "-l\($0)" }),
                .linkedLibrary("c++"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("Foundation"),
                .linkedFramework("Accelerate"),
            ]
        ),
        .executableTarget(
            name: "Minimum",
            dependencies: ["CEngine", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Minimum",
            swiftSettings: [.swiftLanguageMode(.v5)],
            // Sparkle.framework is copied into Contents/Frameworks by scripts/build-app.sh.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
    ]
)
