// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OwnSpace",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ownspace", targets: ["OwnSpace"]),
    ],
    targets: [
        // Finding, sizing and removing junk. No UI, so it can be tested on its own.
        .target(name: "OwnSpaceCore"),
        // Duplicates and organizing photos and files, only inside folders the user picks. Kept apart
        // from the cleaner, so the cleaner's folder guard never has to loosen to make room for it.
        .target(name: "OwnSpaceOrganizer"),
        .executableTarget(name: "OwnSpace", dependencies: ["OwnSpaceCore", "OwnSpaceOrganizer"]),
        .testTarget(name: "OwnSpaceCoreTests", dependencies: ["OwnSpaceCore"]),
        .testTarget(name: "OwnSpaceOrganizerTests", dependencies: ["OwnSpaceOrganizer"]),
    ]
)
