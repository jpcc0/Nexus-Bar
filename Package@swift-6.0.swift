// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "NexusBar", platforms: [.macOS(.v13)], targets: [
    .target(name: "Hardware"),
    .executableTarget(name: "NexusBar", dependencies: ["Hardware"], linkerSettings: [.linkedLibrary("sqlite3"), .linkedFramework("IOKit")])
])
