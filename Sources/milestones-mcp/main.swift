//
//  main.swift
//  milestones-mcp
//
//  Reads MCP messages on stdin, one per line, and forwards them to the
//  Milestones Mac app. The token comes from MILESTONES_MCP_TOKEN; a port in
//  MILESTONES_MCP_PORT skips the search over 7842 to 7852. Logs go to stderr
//  and never carry the token.
//

import Foundation
// The Xcode project behind the signed build compiles the bridge into the
// same module, so the import is only for the Swift package.
#if SWIFT_PACKAGE
    import MilestonesBridge
#endif

let version = "1.0.0"

if CommandLine.arguments.contains("--version") {
    print("milestones-mcp \(version)")
    exit(0)
}

let environment = ProcessInfo.processInfo.environment
var configuration = Bridge.Configuration(token: environment["MILESTONES_MCP_TOKEN"])
if let raw = environment["MILESTONES_MCP_PORT"], let port = Int(raw.trimmingCharacters(in: .whitespaces)),
   (1 ... 65535).contains(port)
{
    configuration.ports = [port]
}

let stdout = FileHandle.standardOutput
let stderr = FileHandle.standardError
let outputLock = NSLock()

let bridge = Bridge(
    configuration: configuration,
    transport: URLSessionSender(),
    launcher: MilestonesLauncher(),
    output: { message in
        outputLock.withLock {
            stdout.write(message + Data([0x0A]))
        }
    },
    log: { text in
        stderr.write(Data("[milestones-mcp] \(text)\n".utf8))
    }
)

stderr.write(Data("[milestones-mcp] \(version) started\n".utf8))

// Top-level await keeps the main thread free: AppKit's running-app lookup
// needs it, and a semaphore wait there deadlocked the first launch check.
do {
    for try await line in FileHandle.standardInput.bytes.lines {
        await bridge.handle(line: Data(line.utf8))
    }
} catch {
    stderr.write(Data("[milestones-mcp] stdin failed: \(error)\n".utf8))
}
await bridge.close()
