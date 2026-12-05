// swift-tools-version:5.9
import PackageDescription

// GeoSwitchCore and geoswitchctl are plain Foundation and build on Linux too,
// so the decision logic, domain validation, hosts editing and IPC can be unit-tested anywhere.
// The privileged helper and the SwiftUI app are macOS-only.

var products: [Product] = [
    .library(name: "GeoSwitchCore", targets: ["GeoSwitchCore"]),
    .executable(name: "geoswitchctl", targets: ["geoswitchctl"]),
]

var targets: [Target] = [
    .target(name: "GeoSwitchCore"),
    .executableTarget(name: "geoswitchctl", dependencies: ["GeoSwitchCore"]),
    .testTarget(name: "GeoSwitchCoreTests", dependencies: ["GeoSwitchCore"]),
]

#if os(macOS)
products += [
    .executable(name: "GeoSwitchHelper", targets: ["GeoSwitchHelper"]),
    .executable(name: "GeoSwitchApp", targets: ["GeoSwitchApp"]),
]
targets += [
    .executableTarget(name: "GeoSwitchHelper", dependencies: ["GeoSwitchCore"]),
    .executableTarget(name: "GeoSwitchApp", dependencies: ["GeoSwitchCore"]),
]
#endif

let package = Package(
    name: "GeoSwitch",
    platforms: [.macOS(.v13)],
    products: products,
    targets: targets
)
