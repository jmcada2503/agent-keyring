// swift-tools-version:6.0
import PackageDescription

// `agent-keyring` is the installed program. `agent-keyring-fake` exists only for tests: it uses a software key and scripted
// answers instead of the Secure Enclave and Touch ID, and is never installed.
let package = Package(
    name: "agent-keyring",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "KeyringCore"),
        .executableTarget(
            name: "agent-keyring", dependencies: ["KeyringCore"],
            exclude: ["Info.plist"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker",
                    "Sources/agent-keyring/Info.plist",
                ])
            ]),
        .target(name: "KeyringFakes", dependencies: ["KeyringCore"]),
        .executableTarget(name: "agent-keyring-fake", dependencies: ["KeyringCore", "KeyringFakes"]),
        .testTarget(name: "KeyringTests", dependencies: ["KeyringCore", "KeyringFakes"]),
    ],
    swiftLanguageModes: [.v5]
)
