// swift-tools-version: 6.0
//
// FliPhotoKit: everything of FliPhoto except the app shell.
//
//   Foundation (done):   FPCore  FPPhysics  FPStage  FPMedia  FPSensory
//   Parts (four tasks):  FPWheel  FPBook  FPPhotoWheel  FPPages
//
// Dependency rules (see ios/ARCHITECTURE.md):
//   FPPhysics and FPSensory depend on nothing of ours. FPCore depends on nothing of ours.
//   FPStage -> FPCore, FPPhysics.   FPMedia -> FPCore.
//   Parts -> foundation only, except FPPhotoWheel -> FPWheel (the wheel engine) and
//   FPPages -> FPWheel (cover drawing). Parts never import FPBook / FPPhotoWheel / FPPages.
//
// Everything that is pure logic must build and test on macOS (`swift test`). UIKit code is
// wrapped in `#if canImport(UIKit)`.

import PackageDescription

let foundation: [Target.Dependency] = ["FPCore", "FPPhysics", "FPStage", "FPMedia", "FPSensory"]

let package = Package(
    name: "FliPhotoKit",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(
            name: "FliPhotoKit",
            targets: [
                "FPCore", "FPPhysics", "FPStage", "FPMedia", "FPSensory",
                "FPWheel", "FPBook", "FPPhotoWheel", "FPPages",
            ]
        ),
        .library(
            name: "FliPhotoWidgetKit",
            targets: [
                "FPCore", "FPPhysics", "FPStage", "FPMedia",
            ]
        ),
    ],
    targets: [
        // Foundation
        .target(name: "FPCore", resources: [.process("Resources")]),
        .target(name: "FPPhysics"),
        .target(name: "FPStage", dependencies: ["FPCore", "FPPhysics"], resources: [.process("Resources")]),
        .target(name: "FPMedia", dependencies: ["FPCore"], resources: [.process("Resources")]),
        .target(name: "FPSensory", resources: [.process("Resources")]),

        // Parts
        .target(name: "FPWheel", dependencies: foundation, resources: [.process("Resources")]),
        .target(name: "FPBook", dependencies: foundation, resources: [.process("Resources")]),
        .target(name: "FPPhotoWheel", dependencies: foundation + ["FPWheel"], resources: [.process("Resources")]),
        .target(name: "FPPages", dependencies: foundation + ["FPWheel"], resources: [.process("Resources")]),

        // Tests (macOS, `swift test`)
        .testTarget(name: "FPCoreTests", dependencies: ["FPCore"]),
        .testTarget(name: "FPPhysicsTests", dependencies: ["FPPhysics"]),
        .testTarget(name: "FPStageTests", dependencies: ["FPStage", "FPCore"]),
        .testTarget(name: "FPMediaTests", dependencies: ["FPMedia", "FPCore"]),
        .testTarget(name: "FPSensoryTests", dependencies: ["FPSensory"]),
        .testTarget(name: "FPWheelTests", dependencies: ["FPWheel", "FPPhysics", "FPMedia", "FPCore"]),
        .testTarget(name: "FPBookTests", dependencies: ["FPBook", "FPCore", "FPPhysics", "FPStage"]),
        .testTarget(name: "FPPhotoWheelTests", dependencies: ["FPPhotoWheel", "FPCore", "FPMedia", "FPPhysics", "FPStage"]),
        .testTarget(name: "FPPagesTests", dependencies: ["FPPages", "FPCore"]),
    ]
)
