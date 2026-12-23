// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "telenow",
    platforms: [.iOS("13.0")],
    products: [.library(name: "telenow", targets: ["telenow"])],
    dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
    targets: [
        .target(name: "telenow", dependencies: [.product(name: "FlutterFramework", package: "FlutterFramework")]),
    ]
)
