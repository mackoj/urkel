// swift-tools-version: 6.2
import PackageDescription

// `SWIFT_SERIALIZATION=1` adds the swift-serialization benchmarks: see `Package.swift` at the repository root.
let serialization = Context.environment["SWIFT_SERIALIZATION"] == "1"

// Urkel's benchmarks, on ordo-one/package-benchmark (https://www.swift.org/blog/benchmarks/). A separate package so
// the benchmark dependency never reaches Urkel's clients. Run from the repository root:
// `swift package --package-path Benchmarks benchmark`.
let package = Package(
    name: "Benchmarks",
    platforms: serialization ? [.macOS("27")] : [.macOS(.v15)],
    dependencies: [
        .package(name: "urkel", path: ".."),
        .package(url: "https://github.com/ordo-one/package-benchmark.git", from: "1.47.1"),
    ]
        + (serialization
            ? [.package(url: "https://github.com/swiftlang/swift-serialization.git", .upToNextMinor(from: "0.1.0"))] : []),
    targets: [
        .executableTarget(
            name: "UrkelBenchmarks",
            dependencies: [
                .product(name: "Benchmark", package: "package-benchmark"),
                .product(name: "UrkelAST", package: "urkel"),
                .product(name: "UrkelParser", package: "urkel"),
                .product(name: "UrkelValidation", package: "urkel"),
                .product(name: "UrkelEmitterSwift", package: "urkel"),
            ]
                + (serialization
                    ? [
                        .product(name: "UrkelSerialization", package: "urkel"),
                        .product(name: "SerializationJSON", package: "swift-serialization"),
                    ] : []),
            path: "Benchmarks/UrkelBenchmarks",
            swiftSettings: strictSettings + (serialization ? [.define("URKEL_SERIALIZATION")] : []),
            plugins: [
                .plugin(name: "BenchmarkPlugin", package: "package-benchmark")
            ]
        ),
        // Reads two `benchmark --format markdown` outputs and prints each benchmark's p50 before and after.
        .executableTarget(name: "p50", path: "Tools/P50", swiftSettings: strictSettings),
        // Reads an exported Time Profiler table and prints the hottest functions (scripts/profile.sh).
        .executableTarget(name: "hotspots", path: "Tools/Hotspots", swiftSettings: strictSettings),
    ],
    swiftLanguageModes: [.v6]
)

var strictSettings: [SwiftSetting] {
    [
        .strictMemorySafety(),
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
        .treatAllWarnings(as: .error),
    ]
}
