// swift-tools-version: 5.9
// Created by a

import PackageDescription

let package = Package(
    name: "SkillManager",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SkillManager", targets: ["SkillManager"])
    ],
    targets: [
        .executableTarget(
            name: "SkillManager",
            path: "SkillManager"
        ),
        .testTarget(
            name: "SkillManagerTests",
            dependencies: ["SkillManager"],
            path: "Tests/SkillManagerTests"
        )
    ]
)
