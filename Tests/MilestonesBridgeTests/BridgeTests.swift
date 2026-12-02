//
//  BridgeTests.swift
//  MilestonesBridgeTests
//
//  The bridge against a fake Milestones server: framing, the session,
//  finding the port, starting the app and the errors the person sees.
//

import Foundation
@testable import MilestonesBridge
import Testing

/// A fake of the app's server: which ports answer, with which token, and
/// what each method returns.
final class FakeServer: HTTPSending, @unchecked Sendable {
    struct Request {
        var method: String
        var port: Int
        var headers: [String: String]
        var body: String
        var rpcMethod: String? {
            (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])?["method"] as? String
        }
    }

    private let lock = NSLock()
    var listeningPorts: Set<Int>
    var token: String
    var useEventStream = false
    var sessions: Set<String> = []
    var requests: [Request] = []
    private var sessionCounter = 0

    init(ports: Set<Int> = [7842], token: String = "good") {
        listeningPorts = ports
        self.token = token
    }

    func send(method: String, url: URL, headers: [String: String], body: Data?) async throws -> HTTPReply {
        try lock.withLock {
            let port = url.port ?? 0
            let text = body.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let request = Request(method: method, port: port, headers: headers, body: text)
            requests.append(request)
            guard listeningPorts.contains(port) else { throw HTTPSendError.unreachable }
            guard headers["Authorization"] == "Bearer \(token)" else {
                return HTTPReply(status: 401, body: Data(#"{"error":"Unauthorized"}"#.utf8))
            }
            if method == "DELETE" {
                if let id = headers["Mcp-Session-Id"] { sessions.remove(id) }
                return HTTPReply(status: 200)
            }
            let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
            let rpcMethod = object["method"] as? String
            if let session = headers["Mcp-Session-Id"] {
                guard sessions.contains(session) else {
                    return HTTPReply(status: 404, body: Data(#"{"error":"Session not found"}"#.utf8))
                }
            } else if rpcMethod != "initialize" {
                return HTTPReply(status: 400, body: Data(#"{"error":{"code":-32600,"message":"Invalid Request: Missing MCP-Session-Id header"},"jsonrpc":"2.0","id":null}"#.utf8))
            }
            guard let id = object["id"] else { return HTTPReply(status: 202) }
            let idJSON = (id as? String).map { "\"\($0)\"" } ?? "\(id)"
            var replyHeaders: [String: String] = [:]
            let result: String
            if rpcMethod == "initialize" {
                sessionCounter += 1
                let session = "session-\(sessionCounter)"
                sessions.insert(session)
                replyHeaders["Mcp-Session-Id"] = session
                result = #"{"protocolVersion":"2025-06-18","serverInfo":{"name":"Milestones"}}"#
            } else {
                result = #"{"tools":[{"name":"list_tasks"}],"port":\#(port)}"#
            }
            let message = "{\n  \"jsonrpc\": \"2.0\",\n  \"id\": \(idJSON),\n  \"result\": \(result)\n}"
            if useEventStream {
                replyHeaders["Content-Type"] = "text/event-stream"
                let event = message.split(separator: "\n").map { "data: \($0)" }.joined(separator: "\n")
                return HTTPReply(status: 200, headers: replyHeaders, body: Data("event: message\n\(event)\n\n".utf8))
            }
            replyHeaders["Content-Type"] = "application/json"
            return HTTPReply(status: 200, headers: replyHeaders, body: Data(message.utf8))
        }
    }

    var posts: [Request] {
        lock.withLock { requests.filter { $0.method == "POST" && !$0.body.contains("milestones-probe") } }
    }
}

final class FakeLauncher: AppLaunching, @unchecked Sendable {
    var running: Bool
    var installed: Bool
    var launches = 0
    var onLaunch: () -> Void = {}

    init(running: Bool = false, installed: Bool = true) {
        self.running = running
        self.installed = installed
    }

    func isRunning() -> Bool { running }

    func launch() -> Bool {
        launches += 1
        guard installed else { return false }
        running = true
        onLaunch()
        return true
    }
}

final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    var logs: [String] = []

    func append(_ data: Data) {
        lock.withLock { items.append(String(decoding: data, as: UTF8.self)) }
    }

    func log(_ text: String) {
        lock.withLock { logs.append(text) }
    }

    var all: [String] { lock.withLock { items } }

    var objects: [[String: Any]] {
        all.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
}

private let initialize = #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#
private let initialized = #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#
private let listTools = #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#

@Suite("Milestones bridge")
struct BridgeTests {
    func makeBridge(
        _ server: FakeServer,
        token: String? = "good",
        launcher: FakeLauncher = FakeLauncher(running: true),
        lines: Lines,
        ports: [Int] = Array(7842 ... 7852)
    ) -> Bridge {
        Bridge(
            configuration: .init(token: token, ports: ports, launchTimeout: .milliseconds(400), pollInterval: .milliseconds(20)),
            transport: server,
            launcher: launcher,
            output: { lines.append($0) },
            log: { lines.log($0) }
        )
    }

    func run(_ bridge: Bridge, _ messages: [String]) async {
        for message in messages {
            await bridge.handle(line: Data(message.utf8))
        }
    }

    @Test("Each answer comes back as one line, and the session and protocol version go with later requests")
    func sessionAndFraming() async {
        let server = FakeServer()
        let lines = Lines()
        let bridge = makeBridge(server, lines: lines)
        await run(bridge, [initialize, initialized, listTools])

        #expect(lines.all.count == 2)
        #expect(lines.all.allSatisfy { !$0.contains("\n") })
        #expect(lines.objects.map { $0["id"] as? Int } == [0, 1])

        let posts = server.posts
        #expect(posts.map(\.rpcMethod) == ["initialize", "notifications/initialized", "tools/list"])
        #expect(posts[0].headers["Mcp-Session-Id"] == nil)
        #expect(posts[2].headers["Mcp-Session-Id"] == "session-1")
        #expect(posts[2].headers["MCP-Protocol-Version"] == "2025-06-18")
        #expect(posts[2].headers["Accept"] == "application/json, text/event-stream")
        #expect(posts.allSatisfy { $0.headers["Authorization"] == "Bearer good" })
    }

    @Test("Event-stream answers give one line per event")
    func eventStream() async {
        let server = FakeServer()
        server.useEventStream = true
        let lines = Lines()
        await run(makeBridge(server, lines: lines), [initialize, initialized, listTools])
        #expect(lines.objects.map { $0["id"] as? Int } == [0, 1])
        #expect(lines.all.allSatisfy { !$0.contains("\n") && !$0.hasPrefix("data:") })
    }

    @Test("A pasted token is trimmed, with or without Bearer, and an unfilled placeholder is none")
    func tokenCleaning() {
        #expect(Bridge.cleanToken("  abc \n") == "abc")
        #expect(Bridge.cleanToken("Bearer abc") == "abc")
        #expect(Bridge.cleanToken("bearer  abc") == "abc")
        #expect(Bridge.cleanToken("${user_config.token}") == nil)
        #expect(Bridge.cleanToken("") == nil)
        #expect(Bridge.cleanToken(nil) == nil)
    }

    @Test("Without a token, every request gets an error that says where to find it")
    func noToken() async {
        let server = FakeServer()
        let lines = Lines()
        await run(makeBridge(server, token: nil, lines: lines), [initialize, initialized])
        #expect(server.requests.isEmpty)
        let error = lines.objects.first?["error"] as? [String: Any]
        #expect(lines.objects.count == 1)
        #expect((error?["message"] as? String)?.contains("Settings > MCP Server") == true)
        #expect(lines.objects.first?["id"] as? Int == 0)
    }

    @Test("A wrong token is reported as such, never as the server being off")
    func wrongToken() async {
        let server = FakeServer(token: "other")
        let lines = Lines()
        let launcher = FakeLauncher(running: true)
        await run(makeBridge(server, launcher: launcher, lines: lines), [initialize])
        let message = (lines.objects.first?["error"] as? [String: Any])?["message"] as? String
        #expect(message == BridgeFailure.tokenRejected.message)
        #expect(launcher.launches == 0)
    }

    @Test("The bridge finds the port the app moved to")
    func findsPort() async {
        let server = FakeServer(ports: [7845])
        let lines = Lines()
        await run(makeBridge(server, lines: lines), [initialize, initialized, listTools])
        let result = lines.objects.last?["result"] as? [String: Any]
        #expect(result?["port"] as? Int == 7845)
        #expect(Set(server.posts.map(\.port)) == [7845])
    }

    @Test("When Milestones isn't running, the bridge starts it and waits for the server")
    func startsApp() async {
        let server = FakeServer(ports: [])
        let launcher = FakeLauncher(running: false)
        launcher.onLaunch = { server.listeningPorts = [7842] }
        let lines = Lines()
        await run(makeBridge(server, launcher: launcher, lines: lines), [initialize, initialized, listTools])
        #expect(launcher.launches == 1)
        #expect(lines.objects.map { $0["id"] as? Int } == [0, 1])
        #expect(lines.objects.allSatisfy { $0["error"] == nil })
    }

    @Test("Milestones open with the server off, and not installed, say so")
    func serverOffOrMissing() async {
        let lines = Lines()
        await run(makeBridge(FakeServer(ports: []), launcher: FakeLauncher(running: true), lines: lines), [initialize])
        #expect((lines.objects.first?["error"] as? [String: Any])?["message"] as? String == BridgeFailure.serverOff.message)

        let missing = Lines()
        let launcher = FakeLauncher(running: false, installed: false)
        await run(makeBridge(FakeServer(ports: []), launcher: launcher, lines: missing), [initialize])
        #expect((missing.objects.first?["error"] as? [String: Any])?["message"] as? String == BridgeFailure.notInstalled.message)
    }

    @Test("A session the app dropped is opened again, and only the retried answer comes back")
    func reopensSession() async {
        let server = FakeServer()
        let lines = Lines()
        let bridge = makeBridge(server, lines: lines)
        await run(bridge, [initialize, initialized])
        server.sessions.removeAll() // the app restarted or the session idled out
        await run(bridge, [listTools])

        #expect(lines.objects.map { $0["id"] as? Int } == [0, 1])
        #expect(lines.objects.allSatisfy { $0["error"] == nil })
        let methods = server.posts.map(\.rpcMethod)
        #expect(methods == [
            "initialize", "notifications/initialized", "tools/list",
            "initialize", "notifications/initialized", "tools/list",
        ])
        #expect(server.posts.last?.headers["Mcp-Session-Id"] == "session-2")
    }

    @Test("When the app quits mid-session, the bridge finds it again on its new port")
    func appMoved() async {
        let server = FakeServer(ports: [7842])
        let lines = Lines()
        let bridge = makeBridge(server, lines: lines)
        await run(bridge, [initialize, initialized])
        server.sessions.removeAll()
        server.listeningPorts = [7843]
        await run(bridge, [listTools])
        let result = lines.objects.last?["result"] as? [String: Any]
        #expect(result?["port"] as? Int == 7843)
    }

    @Test("After the app was gone for a request, the next one opens a new session once it's back")
    func appCameBack() async {
        let server = FakeServer()
        let launcher = FakeLauncher(running: true)
        let lines = Lines()
        let bridge = makeBridge(server, launcher: launcher, lines: lines)
        await run(bridge, [initialize, initialized])
        server.sessions.removeAll()
        server.listeningPorts = []
        await run(bridge, [listTools])
        #expect((lines.objects.last?["error"] as? [String: Any]) != nil)

        server.listeningPorts = [7842]
        await run(bridge, [#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#])
        #expect(lines.objects.last?["id"] as? Int == 2)
        #expect(lines.objects.last?["error"] == nil)
        #expect(Array(server.posts.suffix(3).map(\.rpcMethod)) == ["initialize", "notifications/initialized", "tools/list"])
    }

    @Test("Closing ends the session with DELETE")
    func closeDeletes() async {
        let server = FakeServer()
        let lines = Lines()
        let bridge = makeBridge(server, lines: lines)
        await run(bridge, [initialize, initialized])
        await bridge.close()
        let delete = server.requests.last
        #expect(delete?.method == "DELETE")
        #expect(delete?.headers["Mcp-Session-Id"] == "session-1")
        #expect(server.sessions.isEmpty)
    }

    @Test("Logs never contain the token")
    func logsHideToken() async {
        let server = FakeServer(token: "other")
        let lines = Lines()
        await run(makeBridge(server, token: "secret-value", lines: lines), [initialize, listTools])
        #expect(!lines.logs.isEmpty)
        #expect(lines.logs.allSatisfy { !$0.contains("secret-value") })
        #expect(lines.all.allSatisfy { !$0.contains("secret-value") })
    }

    @Test("Server-sent event data spanning lines is joined")
    func sseParsing() {
        let body = Data("event: message\ndata: {\"a\":\ndata: 1}\n\n: comment\ndata: {\"b\":2}\n\n".utf8)
        let payloads = ServerSentEvents.dataPayloads(in: body).map { String(decoding: $0, as: UTF8.self) }
        #expect(payloads == ["{\"a\":\n1}", "{\"b\":2}"])
    }
}
