// swift-tools-version: 6.2
import PackageDescription

// Looks for mistakes that nobody thought of testing: see docs/fuzzing.md. A separate package, so that it never reaches
// Urkel's clients. Run from the repository root: `swift run --package-path Fuzz urkel-fuzz`.
let package = Package(
    name: "Fuzz",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "urkel", path: "..")],
    targets: [
        .executableTarget(
            name: "urkel-fuzz",
            dependencies: [
                .product(name: "UrkelAST", package: "urkel"),
                .product(name: "UrkelParser", package: "urkel"),
                .product(name: "UrkelValidation", package: "urkel"),
                .product(name: "UrkelEmitterSwift", package: "urkel"),
            ],
            swiftSettings: strictSettings)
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
