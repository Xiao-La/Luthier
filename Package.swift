// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Luthier",
    platforms: [.macOS(.v15), .iOS(.v18), .macCatalyst("26.0")],
    products: [.library(name: "LuthierCore", targets: ["LuthierCore"])],
    targets: [
        // Everything that isn't interface: storage, import, dictionaries. No AppKit or UIKit.
        .target(name: "LuthierCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Luthier", dependencies: ["LuthierCore"]),
        .testTarget(name: "LuthierCoreTests", dependencies: ["LuthierCore"]),
    ],
    swiftLanguageModes: [.v5]
)
