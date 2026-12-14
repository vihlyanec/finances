// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Finances",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "FinanceCore", targets: ["FinanceCore"]),
        .library(name: "Sparkle", targets: ["Sparkle"]),
        .executable(name: "FinanceApp", targets: ["FinanceApp"])
    ],
    targets: [
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15"
        ),
        .target(name: "FinanceCore"),
        .executableTarget(
            name: "FinanceApp",
            dependencies: ["FinanceCore", .target(name: "Sparkle", condition: .when(platforms: [.macOS]))],
            path: "Sources/FinancesApp",
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"], .when(platforms: [.macOS]))
            ]
        ),
        .testTarget(name: "FinanceCoreTests", dependencies: ["FinanceCore"]),
        .testTarget(name: "FinanceAppTests", dependencies: ["FinanceApp"])
    ]
)
