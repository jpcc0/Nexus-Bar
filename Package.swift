// swift-tools-version: 5.8
import PackageDescription
let package = Package(name: "NexusBar", platforms: [.macOS(.v13)], targets: [
    .target(name: "Hardware"),
    .executableTarget(name: "NexusBar", dependencies: ["Hardware"], linkerSettings: [.linkedLibrary("sqlite3"), .linkedFramework("IOKit")])
])
