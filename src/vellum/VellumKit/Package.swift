// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error), .enableUpcomingFeature("MemberImportVisibility")]
/// Geometry code is unusably slow without optimisation, so it is optimised in debug builds too.
let fast: [SwiftSetting] = strict + [.unsafeFlags(["-O"])]

let package = Package(
    name: "VellumKit",
    platforms: [.macOS("27.0"), .iOS("27.0")],
    products: [
        .library(name: "VellumKit", targets: ["SceneCore", "StageEngine", "Renderer", "Journal", "Interaction", "Exercises"]),
        .executable(name: "vellum-render", targets: ["vellum-render"]),
    ],
    targets: [
        .target(name: "SceneCore", resources: [.copy("Resources/Props")], swiftSettings: fast),
        .target(name: "StageEngine", dependencies: ["SceneCore"], swiftSettings: fast),
        .target(name: "Exercises", dependencies: ["SceneCore", "StageEngine"], swiftSettings: fast),
        .target(name: "Renderer", dependencies: ["SceneCore", "StageEngine"], swiftSettings: strict),
        .target(name: "Journal", dependencies: ["SceneCore"], swiftSettings: strict),
        .target(name: "Interaction", dependencies: ["SceneCore", "StageEngine"], swiftSettings: strict + [.defaultIsolation(MainActor.self)]),
        .executableTarget(name: "vellum-render", dependencies: ["SceneCore", "StageEngine", "Renderer", "Exercises"], swiftSettings: strict),
        .testTarget(name: "ExercisesTests", dependencies: ["SceneCore", "StageEngine", "Exercises"], swiftSettings: strict),
        .testTarget(name: "SceneCoreTests", dependencies: ["SceneCore"], swiftSettings: strict),
        .testTarget(name: "StageEngineTests", dependencies: ["SceneCore", "StageEngine"], swiftSettings: strict),
        .testTarget(name: "InteractionTests", dependencies: ["SceneCore", "StageEngine", "Interaction"], swiftSettings: strict),
        .testTarget(name: "RendererTests", dependencies: ["SceneCore", "StageEngine", "Renderer"], swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
