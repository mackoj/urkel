// swift-tools-version: 6.2
import PackageDescription

// The `Serialization` trait builds `UrkelSerialization`: the AST in swift-serialization
// (https://github.com/swiftlang/swift-serialization), Codable's successor: an experiment, off by default.
// swift-serialization 0.1 needs Swift 6.4 and OS 27, and a manifest cannot see which traits are on, so
// `SWIFT_SERIALIZATION=1` raises the floor and turns the trait on: `SWIFT_SERIALIZATION=1 swift test`.
let serialization = Context.environment["SWIFT_SERIALIZATION"] == "1"

// swift-serialization needs swift-syntax 604, which brings a swift-case-paths that depends on swift-issue-reporting while
// swift-custom-dump still depends on its old name, xctest-dynamic-overlay: both declare the same targets.
let serializationPins: [Package.Dependency] = serialization
    ? [.package(url: "https://github.com/pointfreeco/swift-case-paths", "1.0.0"..<"1.9.3")]
    : []

let package = Package(
    name: "Urkel",
    platforms: serialization
        ? [.macOS("27"), .iOS("27"), .tvOS("27"), .watchOS("27"), .visionOS("27")]
        : [.macOS(.v13)],
    products: [
        // Fine-grained library products — import only what you need
        .library(name: "UrkelAST",             targets: ["UrkelAST"]),
        .library(name: "UrkelParser",          targets: ["UrkelParser"]),
        .library(name: "UrkelValidation",      targets: ["UrkelValidation"]),
        .library(name: "UrkelEmitterSwift",    targets: ["UrkelEmitterSwift"]),
        .library(name: "UrkelEmitterMustache", targets: ["UrkelEmitterMustache"]),
        // The AST in swift-serialization. Empty without the `Serialization` trait.
        .library(name: "UrkelSerialization", targets: ["UrkelSerialization"]),
        // Umbrella: re-exports all sub-libraries for convenience
        .library(name: "Urkel", targets: ["Urkel"]),
        .executable(name: "UrkelCLI", targets: ["UrkelCLI"]),
        .plugin(name: "UrkelPlugin", targets: ["UrkelPlugin"]),
        .plugin(name: "UrkelGenerate", targets: ["UrkelGenerate"])
    ],
    traits: [
        .trait(
            name: "Serialization",
            description: "Builds UrkelSerialization against swift-serialization. Needs Swift 6.4 and OS 27: set SWIFT_SERIALIZATION=1."
        ),
        .default(enabledTraits: serialization ? ["Serialization"] : []),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-serialization.git", .upToNextMinor(from: "0.1.0")),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.4.0"),
        .package(url: "https://github.com/pointfreeco/swift-parsing", from: "0.13.0"),
        // 2.1 and later don't build for macOS with Swift 6.2, this package's minimum.
        .package(url: "https://github.com/hummingbird-project/swift-mustache", "2.0.0"..<"2.1.0"),
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", from: "1.12.0"),
        .package(url: "https://github.com/swiftlang/swift-syntax", "601.0.0"..<"700.0.0"),
        .package(url: "https://github.com/swiftlang/swift-docc-plugin", from: "1.1.0")
    ] + serializationPins,
    targets: [
        // ── Core sub-targets (ordered by dependency depth) ──────────────────

        // 1. Pure AST value types — zero external dependencies
        .target(
            name: "UrkelAST",
            path: "Sources/UrkelAST",
            swiftSettings: strictSettings
        ),
        .target(
            name: "UrkelSerialization",
            dependencies: ["UrkelAST", serializationProduct("Serialization")],
            swiftSettings: strictSettings + serializationSettings
        ),

        // 2. Parser — depends on UrkelAST + swift-parsing
        .target(
            name: "UrkelParser",
            dependencies: [
                "UrkelAST",
                .product(name: "Parsing", package: "swift-parsing"),
            ],
            path: "Sources/UrkelParser",
            swiftSettings: strictSettings
        ),

        // 3. Validator — depends on UrkelAST only
        .target(
            name: "UrkelValidation",
            dependencies: ["UrkelAST"],
            path: "Sources/UrkelValidation",
            swiftSettings: strictSettings
        ),

        // 4a. Swift code emitter — depends on UrkelAST + SwiftSyntax
        .target(
            name: "UrkelEmitterSwift",
            dependencies: [
                "UrkelAST",
                .product(name: "SwiftSyntax",        package: "swift-syntax"),
                .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
                .product(name: "SwiftParser",        package: "swift-syntax"),
            ],
            path: "Sources/UrkelEmitterSwift",
            swiftSettings: strictSettings
        ),

        // 4b. Mustache template emitter — depends on UrkelAST + swift-mustache
        .target(
            name: "UrkelEmitterMustache",
            dependencies: [
                "UrkelAST",
                .product(name: "Mustache", package: "swift-mustache"),
            ],
            path: "Sources/UrkelEmitterMustache",
            resources: [.process("Templates")],
            swiftSettings: strictSettings
        ),

        // 5. Umbrella — orchestration, config, watch service
        //    Re-exports all sub-targets for backward-compatible `import Urkel`
        .target(
            name: "Urkel",
            dependencies: [
                "UrkelAST",
                "UrkelParser",
                "UrkelValidation",
                "UrkelEmitterSwift",
                "UrkelEmitterMustache",
            ],
            path: "Sources/Urkel",
            swiftSettings: strictSettings
        ),
        .executableTarget(
            name: "UrkelCLI",
            dependencies: [
                "Urkel",
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ],
            path: "Sources/UrkelCLI",
            swiftSettings: strictSettings
        ),
        .plugin(
            name: "UrkelPlugin",
            capability: .buildTool(),
            dependencies: ["UrkelCLI"]
        ),
        .plugin(
            name: "UrkelGenerate",
            capability: .command(
                intent: .custom(
                    verb: "urkel-generate",
                    description: "Generate checked-in Urkel Swift files from .urkel sources"
                ),
                permissions: [
                    .writeToPackageDirectory(
                        reason: "Generate checked-in Swift files from .urkel sources."
                    )
                ]
            ),
            dependencies: ["UrkelCLI"],
            path: "Plugins/UrkelGenerate"
        ),
        .testTarget(
            name: "UrkelTests",
            dependencies: [
                "Urkel",
                "UrkelAST",
                "UrkelParser",
                "UrkelValidation",
                "UrkelEmitterSwift",
                "UrkelEmitterMustache",
                "UrkelCLI",
                "UrkelSerialization",
                serializationProduct("SerializationJSON"),
                .product(name: "SnapshotTesting",       package: "swift-snapshot-testing"),
                .product(name: "InlineSnapshotTesting", package: "swift-snapshot-testing")
            ],
            swiftSettings: strictSettings + serializationSettings
        )
    ],
    swiftLanguageModes: [.v6]
)

func serializationProduct(_ name: String) -> Target.Dependency {
    .product(name: name, package: "swift-serialization", condition: .when(traits: ["Serialization"]))
}

var serializationSettings: [SwiftSetting] {
    [.define("URKEL_SERIALIZATION", .when(traits: ["Serialization"]))]
}

// Swift 6.2 is the floor: every setting below exists from tools 6.2 (SE-0458 strict memory safety, SE-0480 warning
// control). Swift 6 language mode already enables strict concurrency checking. Plugin targets take no swiftSettings.
var strictSettings: [SwiftSetting] {
    [
        .strictMemorySafety(),
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
        .treatAllWarnings(as: .error),
    ]
}
