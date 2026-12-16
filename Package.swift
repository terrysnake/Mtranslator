// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Mtranslator",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS("14.2")],
    products: [.executable(name: "Mtranslator", targets: ["Mtranslator"])],
    targets: [
        .executableTarget(name: "Mtranslator"),
        .testTarget(name: "MtranslatorTests", dependencies: ["Mtranslator"])
    ]
)
