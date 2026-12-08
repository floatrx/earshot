// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TapSpike",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "tapspike",
            exclude: ["Info.plist"],
            linkerSettings: [
                // Embed an Info.plist so TCC sees the usage descriptions.
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                              "-Xlinker", "Sources/tapspike/Info.plist"])
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
