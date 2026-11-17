// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PhoneKeysShared",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "PhoneKeysShared", targets: ["PhoneKeysShared"]),
    ],
    targets: [
        .target(name: "PhoneKeysShared"),
        .testTarget(name: "PhoneKeysSharedTests", dependencies: ["PhoneKeysShared"]),
    ]
)
