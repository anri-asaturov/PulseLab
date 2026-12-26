// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PulseLab",
    platforms: [.macOS(.v15)],
    targets: [
        // Everything that isn't UI: sessions, device discovery and I/O, LED programs.
        .target(name: "PulseCore"),
        .executableTarget(name: "PulseLab", dependencies: ["PulseCore"]),
        // Checks the programs with the LED engine of SidePulse's firmware.
        .testTarget(
            name: "PulseCoreTests",
            dependencies: ["PulseCore"],
            resources: [.embedInCode("Resources/sdled.wasm")],
            linkerSettings: [.linkedFramework("JavaScriptCore")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
