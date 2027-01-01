// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Showcase",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(name: "Showcase", targets: ["Showcase"]),
    ],
    dependencies: [
        // Local Urkel checkout — the parent of the Examples/ folder.
        .package(name: "urkel", path: "../../"),
    ],
    targets: [
        .target(
            name: "Showcase",
            dependencies: [],
            swiftSettings: strictSettings,
            plugins: [
                .plugin(name: "UrkelPlugin", package: "urkel"),
            ]
        ),
        .testTarget(name: "ShowcaseTests", dependencies: ["Showcase"], swiftSettings: strictSettings),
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
