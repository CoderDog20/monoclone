// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "MonoClone",
    platforms: [.macOS("26.0")],
    targets: [.executableTarget(name: "MonoClone", path: "Sources/MonoClone"),
              .testTarget(name: "MonoCloneTests", dependencies: ["MonoClone"])]
)
