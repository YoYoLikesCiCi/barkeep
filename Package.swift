// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "BarKeep",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "BarKeep", targets: ["BarKeep"])
    ],
    targets: [
        .executableTarget(
            name: "BarKeep",
            path: "Sources/BarKeep",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist"
                ])
            ]
        )
    ]
)
