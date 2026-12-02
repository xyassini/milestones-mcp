//
//  Bridge.swift
//  MilestonesBridge
//
//  Forwards newline-delimited JSON-RPC from a stdio MCP client (Claude
//  Desktop) to the Streamable HTTP server of the Milestones Mac app, and
//  writes each answer back as one line. It finds the app's port, starts the
//  app when it isn't running, keeps the session, and starts a new session
//  when the app has dropped the old one (an app restart, an hour idle).
//

import Foundation

/// One HTTP answer. Header names are lowercased.
public struct HTTPReply: Sendable, Equatable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value) })
        self.body = body
    }
}

/// Sends one HTTP request. Throws `HTTPSendError.unreachable` when nothing
/// listens on the port.
public protocol HTTPSending: Sendable {
    func send(method: String, url: URL, headers: [String: String], body: Data?) async throws -> HTTPReply
}

public enum HTTPSendError: Error, Equatable {
    case unreachable
}

/// Finds and starts the Milestones app.
public protocol AppLaunching: Sendable {
    func isRunning() -> Bool
    /// Starts the app in the background. False when it isn't installed.
    func launch() -> Bool
}

/// Why a message couldn't reach Milestones, in words for the person.
public enum BridgeFailure: Error, Equatable, Sendable {
    case noToken
    case tokenRejected
    case notInstalled
    case serverOff
    case unexpected(status: Int)

    public var message: String {
        switch self {
        case .noToken:
            return "No Milestones token. In Milestones, open Settings > MCP Server, copy the token, "
                + "and paste it into this extension's settings in Claude."
        case .tokenRejected:
            return "Milestones didn't accept the token. Copy it again from Milestones > Settings > MCP Server "
                + "(it changes when you regenerate it) and paste it into this extension's settings in Claude."
        case .notInstalled:
            return "Milestones isn't installed on this Mac, or it didn't start. Open Milestones and try again."
        case .serverOff:
            return "Milestones is open but its MCP server is off. Turn it on in Milestones > Settings > "
                + "MCP Server (it needs Milestones Pro)."
        case let .unexpected(status):
            return "Milestones answered with HTTP \(status). Check Milestones > Settings > MCP Server."
        }
    }
}

public actor Bridge {
    public struct Configuration: Sendable {
        public var token: String?
        public var ports: [Int]
        /// How long to wait for the server after starting the app.
        public var launchTimeout: Duration
        public var pollInterval: Duration

        public init(
            token: String?,
            ports: [Int] = Array(7842 ... 7852),
            launchTimeout: Duration = .seconds(10),
            pollInterval: Duration = .milliseconds(250)
        ) {
            self.token = Bridge.cleanToken(token)
            self.ports = ports
            self.launchTimeout = launchTimeout
            self.pollInterval = pollInterval
        }
    }

    private let configuration: Configuration
    private let transport: any HTTPSending
    private let launcher: any AppLaunching
    private let output: @Sendable (Data) -> Void
    private let log: @Sendable (String) -> Void

    private var port: Int?
    private var sessionID: String?
    private var protocolVersion: String?
    /// Kept to open a new session when the app has dropped the old one.
    private var initializeMessage: Data?
    private var initializedNotification: Data?

    public init(
        configuration: Configuration,
        transport: any HTTPSending,
        launcher: any AppLaunching,
        output: @escaping @Sendable (Data) -> Void,
        log: @escaping @Sendable (String) -> Void
    ) {
        self.configuration = configuration
        self.transport = transport
        self.launcher = launcher
        self.output = output
        self.log = log
    }

    /// Accepts a token as pasted: trims it and drops a leading "Bearer ".
    /// Anything Claude didn't substitute (`${user_config.token}`) counts as
    /// none.
    nonisolated static func cleanToken(_ raw: String?) -> String? {
        guard var token = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else { return nil }
        if token.lowercased().hasPrefix("bearer ") {
            token = String(token.dropFirst("bearer ".count)).trimmingCharacters(in: .whitespaces)
        }
        if token.isEmpty || token.hasPrefix("${") { return nil }
        return token
    }

    // MARK: - Messages

    /// Handles one line from the client. Call it for each line in order and
    /// wait for it: answers come out in the order the requests went in.
    public func handle(line: Data) async {
        let message = Self.trimmed(line)
        guard !message.isEmpty else { return }
        let info = MessageInfo(message)

        switch info.method {
        case "initialize":
            initializeMessage = message
            initializedNotification = nil
            sessionID = nil
        case "notifications/initialized":
            initializedNotification = message
        default:
            break
        }

        do {
            guard configuration.token != nil else { throw BridgeFailure.noToken }
            let reply = try await forward(message, isInitialize: info.method == "initialize")
            emit(reply, for: info)
        } catch let failure as BridgeFailure {
            log(failure.message)
            if let id = info.id {
                output(Self.errorResponse(id: id, message: failure.message))
            }
        } catch {
            log("Unexpected error: \(error)")
            if let id = info.id {
                output(Self.errorResponse(id: id, message: "Couldn't reach Milestones: \(error.localizedDescription)"))
            }
        }
    }

    /// Ends the session, as the client has gone.
    public func close() async {
        guard let port, let sessionID else { return }
        var headers = baseHeaders()
        headers["Mcp-Session-Id"] = sessionID
        _ = try? await transport.send(method: "DELETE", url: Self.url(port), headers: headers, body: nil)
        self.sessionID = nil
    }

    // MARK: - Forwarding

    /// Sends a message, finding the server first and starting a new session
    /// once if the app has forgotten this one or moved.
    private func forward(_ message: Data, isInitialize: Bool) async throws -> HTTPReply {
        var retried = false
        while true {
            let port = try await connectedPort()
            do {
                // A failure earlier may have left no session (the app quit
                // and came back): open one before anything but initialize.
                if sessionID == nil, !isInitialize, initializeMessage != nil {
                    try await reopenSession(on: port)
                }
                let reply = try await post(message, to: port)
                if reply.status == 404, sessionID != nil, !isInitialize, !retried {
                    log("Milestones ended the session; starting a new one.")
                    sessionID = nil
                    retried = true
                    try await reopenSession(on: port)
                    continue
                }
                return reply
            } catch HTTPSendError.unreachable {
                guard !retried else { throw BridgeFailure.serverOff }
                log("Milestones stopped answering on port \(port); looking for it again.")
                self.port = nil
                sessionID = nil
                retried = true
                if !isInitialize {
                    let newPort = try await connectedPort()
                    try await reopenSession(on: newPort)
                }
            }
        }
    }

    private func post(_ message: Data, to port: Int) async throws -> HTTPReply {
        var headers = baseHeaders()
        headers["Content-Type"] = "application/json"
        headers["Accept"] = "application/json, text/event-stream"
        if let sessionID { headers["Mcp-Session-Id"] = sessionID }
        if let protocolVersion { headers["MCP-Protocol-Version"] = protocolVersion }
        let reply = try await transport.send(method: "POST", url: Self.url(port), headers: headers, body: message)
        switch reply.status {
        case 200 ..< 300:
            if let id = reply.headers["mcp-session-id"] { sessionID = id }
            return reply
        case 401, 403:
            throw BridgeFailure.tokenRejected
        case 404 where sessionID != nil:
            return reply
        default:
            throw BridgeFailure.unexpected(status: reply.status)
        }
    }

    private func reopenSession(on port: Int) async throws {
        guard let initializeMessage else { return }
        let reply = try await post(initializeMessage, to: port)
        readProtocolVersion(from: reply)
        if let initializedNotification {
            _ = try await post(initializedNotification, to: port)
        }
    }

    private func emit(_ reply: HTTPReply, for info: MessageInfo) {
        if info.method == "initialize" { readProtocolVersion(from: reply) }
        for message in Self.messages(in: reply) {
            output(message)
        }
    }

    private func readProtocolVersion(from reply: HTTPReply) {
        for message in Self.messages(in: reply) {
            if let object = try? JSONSerialization.jsonObject(with: message) as? [String: Any],
               let result = object["result"] as? [String: Any],
               let version = result["protocolVersion"] as? String
            {
                protocolVersion = version
            }
        }
    }

    private func baseHeaders() -> [String: String] {
        ["Authorization": "Bearer \(configuration.token ?? "")"]
    }

    // MARK: - Finding the server

    private func connectedPort() async throws -> Int {
        if let port { return port }
        var sawRejection = false
        if let found = try await probePorts(sawRejection: &sawRejection) {
            port = found
            return found
        }
        if sawRejection { throw BridgeFailure.tokenRejected }
        if launcher.isRunning() { throw BridgeFailure.serverOff }

        log("Starting Milestones.")
        guard launcher.launch() else { throw BridgeFailure.notInstalled }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: configuration.launchTimeout)
        while clock.now < deadline {
            try await Task.sleep(for: configuration.pollInterval)
            if let found = try await probePorts(sawRejection: &sawRejection) {
                port = found
                return found
            }
            if sawRejection { throw BridgeFailure.tokenRejected }
        }
        throw launcher.isRunning() ? BridgeFailure.serverOff : BridgeFailure.notInstalled
    }

    /// A port is Milestones' when a ping without a session gets the server's
    /// "missing session" answer, which comes only after the token passed.
    private func probePorts(sawRejection: inout Bool) async throws -> Int? {
        let ping = Data(#"{"jsonrpc":"2.0","id":"milestones-probe","method":"ping"}"#.utf8)
        for port in configuration.ports {
            var headers = baseHeaders()
            headers["Content-Type"] = "application/json"
            headers["Accept"] = "application/json, text/event-stream"
            guard let reply = try? await transport.send(method: "POST", url: Self.url(port), headers: headers, body: ping)
            else { continue }
            if reply.status == 400,
               String(decoding: reply.body, as: UTF8.self).range(of: "mcp-session-id", options: .caseInsensitive) != nil
            {
                return port
            }
            if reply.status == 401 { sawRejection = true }
        }
        return nil
    }

    // MARK: - Framing

    nonisolated static func url(_ port: Int) -> URL {
        URL(string: "http://127.0.0.1:\(port)/mcp")!
    }

    /// The JSON-RPC messages in an answer: the body of a JSON answer, or the
    /// data of each event in an event stream, each made one line.
    nonisolated static func messages(in reply: HTTPReply) -> [Data] {
        let contentType = reply.headers["content-type"] ?? ""
        if contentType.contains("text/event-stream") {
            return ServerSentEvents.dataPayloads(in: reply.body).map(trimmed).filter { !$0.isEmpty }
        }
        let body = trimmed(reply.body)
        return body.isEmpty ? [] : [body]
    }

    /// JSON can hold a line break only between tokens (inside a string it is
    /// escaped), so dropping them keeps the message and makes it one line.
    nonisolated static func trimmed(_ data: Data) -> Data {
        Data(data.filter { $0 != 0x0A && $0 != 0x0D })
            .trimmingASCIIWhitespace()
    }

    nonisolated static func errorResponse(id: JSONValue, message: String) -> Data {
        let object: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id.foundationValue,
            "error": ["code": -32000, "message": message],
        ]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }
}

/// The id and method of a JSON-RPC message.
struct MessageInfo {
    var id: JSONValue?
    var method: String?

    init(_ data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any]
        else { return }
        method = object["method"] as? String
        if let raw = object["id"] {
            if let string = raw as? String {
                id = .string(string)
            } else if let number = raw as? NSNumber {
                id = .number(number)
            }
        }
    }
}

/// A JSON-RPC id: a string or a number.
public enum JSONValue: Equatable, @unchecked Sendable {
    case string(String)
    case number(NSNumber)

    var foundationValue: Any {
        switch self {
        case let .string(value): return value
        case let .number(value): return value
        }
    }
}

enum ServerSentEvents {
    /// The `data` of each event, its lines joined with line breaks.
    static func dataPayloads(in body: Data) -> [Data] {
        let text = String(decoding: body, as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var payloads: [Data] = []
        var lines: [String] = []
        func flush() {
            if !lines.isEmpty { payloads.append(Data(lines.joined(separator: "\n").utf8)) }
            lines = []
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("data:") {
                var value = line.dropFirst("data:".count)
                if value.first == " " { value = value.dropFirst() }
                lines.append(String(value))
            }
        }
        flush()
        return payloads
    }
}

extension Data {
    func trimmingASCIIWhitespace() -> Data {
        let isSpace: (UInt8) -> Bool = { $0 == 0x20 || $0 == 0x09 }
        guard let start = firstIndex(where: { !isSpace($0) }),
              let end = lastIndex(where: { !isSpace($0) })
        else { return Data() }
        return Data(self[start ... end])
    }
}
