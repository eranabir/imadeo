// swift-tools-version: 5.10
import PackageDescription
let package = Package(
    name: "ImadeoNativeLibrary",
    platforms: [.iOS(.v17)],
    products: [.library(name: "ImadeoNativeLibrary", targets: ["ImadeoNativeLibrary"])],
    targets: [
        .target(name: "ImadeoNativeLibrary", path: "ios/NativeLibrary"),
        .testTarget(name: "ImadeoNativeLibraryTests", dependencies: ["ImadeoNativeLibrary"], path: "Tests")
    ]
)
