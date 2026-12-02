//
//  SystemSupport.swift
//  MilestonesBridge
//
//  The real HTTP client and app launcher behind the bridge.
//

import AppKit
import Foundation

public struct URLSessionSender: HTTPSending {
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        configuration.connectionProxyDictionary = [:]
        session = URLSession(configuration: configuration)
    }

    public func send(method: String, url: URL, headers: [String: String], body: Data?) async throws -> HTTPReply {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        do {
            let (data, response) = try await session.data(for: request)
            let http = response as? HTTPURLResponse
            var replyHeaders: [String: String] = [:]
            for (name, value) in http?.allHeaderFields ?? [:] {
                if let name = name as? String, let value = value as? String {
                    replyHeaders[name] = value
                }
            }
            return HTTPReply(status: http?.statusCode ?? 0, headers: replyHeaders, body: data)
        } catch let error as URLError
            where [.cannotConnectToHost, .networkConnectionLost, .cannotFindHost, .timedOut].contains(error.code)
        {
            throw HTTPSendError.unreachable
        }
    }
}

/// The App Store build, then the Setapp build. The Debug build counts as
/// running so a developer's Debug app is used, but it's never started.
public struct MilestonesLauncher: AppLaunching {
    static let launchableBundleIDs = ["io.zeriouh.milestones", "io.zeriouh.milestones-setapp"]
    static let runningBundleIDs = launchableBundleIDs + ["io.zeriouh.milestones.debug"]

    public init() {}

    public func isRunning() -> Bool {
        Self.runningBundleIDs.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
    }

    public func launch() -> Bool {
        for bundleID in Self.launchableBundleIDs {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            // -g: in the background, so Claude keeps the focus.
            process.arguments = ["-g", "-b", bundleID]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0 { return true }
            } catch {
                continue
            }
        }
        return false
    }
}
