// swift-tools-version: 6.2
import PackageDescription

// JiggleKit is everything the Jiggle apps share: the library mirror over
// Jinx (JiggleKit) and the SwiftUI views (JiggleUI).  The apps themselves
// are little more than an entry point.
let package = Package(
  name: "JiggleKit",
  platforms: [
    .macOS("27.0"),
    .iOS("27.0"),
  ],
  products: [
    .library(name: "JiggleKit", targets: ["JiggleKit"]),
    .library(name: "JiggleUI", targets: ["JiggleUI"]),
  ],
  dependencies: [
    .package(path: "../../../Jinx"),
  ],
  targets: [
    .target(
      name: "JiggleKit",
      dependencies: [
        .product(name: "Jinx", package: "Jinx"),
        .product(name: "JinxJSON", package: "Jinx"),
        .product(name: "JinxStore", package: "Jinx"),
        .product(name: "JinxWire", package: "Jinx"),
      ]
    ),
    .target(name: "JiggleUI", dependencies: ["JiggleKit"]),
    .testTarget(name: "JiggleKitTests", dependencies: ["JiggleKit"]),
  ]
)
