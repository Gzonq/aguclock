// swift-tools-version: 6.0
// AguCore：纯逻辑（解析、句子模板、排程换算），不依赖 UIKit/AlarmKit/SwiftData，Mac 上 `swift test` 即可验证。
import PackageDescription

let package = Package(
    name: "AguCore",
    platforms: [.iOS("26.1"), .macOS(.v15)],
    products: [.library(name: "AguCore", targets: ["AguCore"])],
    targets: [
        .target(name: "AguCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "AguCoreTests", dependencies: ["AguCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
