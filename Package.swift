// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Finances",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "FinanceCore", targets: ["FinanceCore"]),
        .executable(name: "FinanceApp", targets: ["FinanceApp"])
    ],
    targets: [
        .target(name: "FinanceCore"),
        .executableTarget(name: "FinanceApp", dependencies: ["FinanceCore"], path: "Sources/FinancesApp"),
        .testTarget(name: "FinanceCoreTests", dependencies: ["FinanceCore"]),
        .testTarget(name: "FinanceAppTests", dependencies: ["FinanceApp"])
    ]
)
