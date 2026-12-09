// swift-tools-version:5.7
import PackageDescription

// CascadeCore holds all window-management logic and has no dependency on AppKit, so it
// (and its tests) also builds on Linux. The application target needs macOS.

var products: [Product] = [
    .library(name: "CascadeCore", targets: ["CascadeCore"])
]

var targets: [Target] = [
    .target(name: "CascadeCore", path: "Sources/CascadeCore"),
    .testTarget(name: "CascadeCoreTests", dependencies: ["CascadeCore"], path: "Tests/CascadeCoreTests")
]

#if os(macOS)
products.append(.executable(name: "Cascade", targets: ["Cascade"]))
targets.append(.executableTarget(name: "Cascade", dependencies: ["CascadeCore"], path: "Sources/Cascade"))
#endif

let package = Package(
    name: "Cascade",
    platforms: [.macOS(.v13)],
    products: products,
    targets: targets
)
