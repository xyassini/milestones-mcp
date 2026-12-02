// swift-tools-version: 6.0
//
// The helper inside Milestones.mcpb: Claude Desktop starts it as a local
// stdio server, and it forwards every message to the MCP server that the
// Milestones Mac app runs on 127.0.0.1. It is not part of the app: it ships
// from the website, signed with the Developer ID and notarized.

import PackageDescription

let package = Package(
    name: "MilestonesMCPBridge",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "milestones-mcp", targets: ["milestones-mcp"]),
    ],
    targets: [
        .target(name: "MilestonesBridge"),
        .executableTarget(name: "milestones-mcp", dependencies: ["MilestonesBridge"]),
        .testTarget(name: "MilestonesBridgeTests", dependencies: ["MilestonesBridge"]),
    ],
    swiftLanguageModes: [.v6]
)
