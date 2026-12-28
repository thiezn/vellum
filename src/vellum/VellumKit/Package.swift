// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error), .enableUpcomingFeature("MemberImportVisibility")]
/// Geometry code is unusably slow without optimisation, so it is optimised in debug builds too.
let fast: [SwiftSetting] = strict + [.unsafeFlags(["-O"])]

let package = Package(
    name: "VellumKit",
    platforms: [.macOS("27.0"), .iOS("27.0")],
    products: [
        .library(name: "VellumKit", targets: ["Geometry", "Figure", "SceneCore", "StageEngine", "Renderer", "Journal", "Interaction", "Exercises", "Analysis", "Export"]),
        .executable(name: "vellum-render", targets: ["vellum-render"]),
    ],
    targets: [
        .target(name: "Geometry", swiftSettings: fast),
        .target(name: "Figure", dependencies: ["Geometry"], resources: [.copy("Resources/body.vbody"), .copy("Resources/anatomy.json")], swiftSettings: fast),
        .target(name: "SceneCore", dependencies: ["Geometry", "Figure"], resources: [.copy("Resources/Props")], swiftSettings: fast),
        .target(name: "StageEngine", dependencies: ["Geometry", "Figure", "SceneCore"], swiftSettings: fast),
        .target(name: "Exercises", dependencies: ["Geometry", "Figure", "SceneCore", "StageEngine"], resources: [.copy("Resources/Drapes")], swiftSettings: fast),
        .target(name: "Renderer", dependencies: ["Geometry", "Figure", "SceneCore", "StageEngine"], swiftSettings: fast),
        .target(name: "Analysis", dependencies: ["Geometry", "SceneCore", "StageEngine"], swiftSettings: fast),
        .target(name: "Journal", dependencies: ["Geometry", "Figure", "SceneCore", "Analysis"], swiftSettings: strict),
        .target(name: "Interaction", dependencies: ["Geometry", "Figure", "SceneCore", "StageEngine"], swiftSettings: strict + [.defaultIsolation(MainActor.self)]),
        .target(name: "Export", dependencies: ["Geometry", "SceneCore", "StageEngine"], swiftSettings: fast),
        .executableTarget(name: "vellum-render", dependencies: ["Export", "Geometry", "Figure", "SceneCore", "StageEngine", "Renderer", "Exercises"], swiftSettings: strict),
        .testTarget(name: "FigureTests", dependencies: ["Geometry", "Figure"], resources: [.copy("Resources/anny-reference.vbody")], swiftSettings: strict),
        .testTarget(name: "ExercisesTests", dependencies: ["Geometry", "Figure", "SceneCore", "StageEngine", "Exercises"], swiftSettings: strict),
        .testTarget(name: "SceneCoreTests", dependencies: ["Geometry", "Figure", "SceneCore"], swiftSettings: strict),
        .testTarget(name: "StageEngineTests", dependencies: ["Geometry", "Figure", "SceneCore", "StageEngine"], swiftSettings: strict),
        .testTarget(name: "InteractionTests", dependencies: ["Geometry", "Figure", "SceneCore", "StageEngine", "Interaction"], swiftSettings: strict),
        .testTarget(name: "AnalysisTests", dependencies: ["Geometry", "SceneCore", "StageEngine", "Exercises", "Analysis"], swiftSettings: strict),
        .testTarget(name: "JournalTests", dependencies: ["Geometry", "SceneCore", "StageEngine", "Analysis", "Journal"], swiftSettings: strict),
        .testTarget(name: "ExportTests", dependencies: ["Geometry", "SceneCore", "StageEngine", "Exercises", "Export"], swiftSettings: strict),
        .testTarget(name: "RendererTests", dependencies: ["Geometry", "Figure", "SceneCore", "StageEngine", "Renderer"], swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
