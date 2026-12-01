// swift-tools-version: 5.10
import PackageDescription
let package = Package(name: "ImadeoCore", products: [.library(name: "ImadeoCore", targets: ["ImadeoCore"])], targets: [.target(name: "ImadeoCore", path: "Core"), .testTarget(name: "ImadeoCoreTests", dependencies: ["ImadeoCore"], path: "CoreTests")])
