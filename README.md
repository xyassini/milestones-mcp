# Milestones for Claude

Two ways to connect Claude to [Milestones](https://getmilestones.app), the project planner for Mac, iPhone, iPad and Apple Watch, through the MCP server built into the Milestones Mac app:

- **The plugin** for Claude Code and Cowork, in [`plugin/`](plugin/): the server plus skills to plan a project, review your week and sort your Inbox.

  ```
  /plugin install milestones --marketplace xyassini/milestones-mcp
  ```

- **The extension** for Claude Desktop's chat, below.

Both need Milestones Pro on a Mac with the server turned on in Milestones > Settings > MCP Server.

## Milestones for Claude Desktop

The extension lets Claude Desktop read your projects, milestones and tasks and add or update them.

**To install it, download `Milestones.mcpb` from [getmilestones.app/claude](https://getmilestones.app/claude/)** (or the [latest release](https://github.com/xyassini/milestones-mcp/releases/latest)), open it in Claude Desktop and paste the token from Milestones > Settings > MCP Server.

The extension's source is in this repository, published so you can see exactly what runs on your Mac.

### How it works

Claude Desktop starts local extensions as programs it talks to over stdin and stdout. Milestones' server speaks MCP over HTTP on `127.0.0.1` instead, so the extension holds a small helper, `milestones-mcp`, that passes messages between the two:

- It reads one JSON-RPC message per line on stdin and POSTs it to `http://127.0.0.1:<port>/mcp` with `Authorization: Bearer $MILESTONES_MCP_TOKEN`, then writes each answer (JSON or server-sent events) as one line on stdout. Logs go to stderr and never include the token.
- It finds the port by trying 7842 to 7852: Milestones' server is the one that answers a ping without a session with "missing MCP-Session-Id", which it says only after the token passed. `MILESTONES_MCP_PORT` (the extension's Port setting, 0 by default) skips the search.
- When nothing answers and Milestones isn't running, it starts Milestones in the background (`open -g -b`, the App Store build, then the Setapp build) and waits up to 10 seconds.
- It keeps the session and opens a new one by itself when the app has dropped it (a restart, an hour idle) or moved to another port.
- A request it couldn't deliver gets a JSON-RPC error in words: no token, token not accepted, server turned off in Settings, Milestones not installed.
- It ends the session with `DELETE` when stdin closes.

It talks to nothing but `127.0.0.1`, and your tasks never leave your Mac through it.

### Layout

- `Sources/MilestonesBridge`: the forwarding logic (`Bridge`), the HTTP client and the app launcher.
- `Sources/milestones-mcp`: the command-line entry point.
- `HelperApp/`: an Xcode project that builds the same sources as `milestones-mcp.app`. It is an app only so Xcode's Developer ID export can sign it; it has no window or Dock icon, and Claude runs its executable directly.
- `Tests/MilestonesBridgeTests`: the bridge against a fake server.
- `bundle/manifest.json`, `bundle/icon.png`: the [MCPB](https://github.com/modelcontextprotocol/mcpb) manifest (v0.3) and its icon.
- `scripts/pack.sh`: builds the extension into `dist/`.
- `scripts/refresh_tools.py`: rewrites the manifest's tool list from a running server.

### Build and test

Needs Xcode 16 or newer on macOS 13 or newer.

```bash
swift test
```

```bash
scripts/pack.sh
```

That gives `dist/Milestones-local.mcpb`, ad-hoc signed, which runs only on the Mac that built it. A release build is signed with the Developer ID and notarized:

```bash
scripts/pack.sh --release
```

It archives the helper app, has Xcode export it with the team's cloud-managed Developer ID, notarizes it with the `APPLE_NOTARY_KEYCHAIN_PROFILE` notarytool profile (or `NOTARY_PROFILE`), staples the ticket and writes `dist/Milestones.mcpb`. Bump `version` in `bundle/manifest.json`, `MARKETING_VERSION` in the helper project and `version` in `Sources/milestones-mcp/main.swift` together (the pack script checks that the manifest and the helper agree).

When the app's tools change, refresh the manifest with Milestones open and the server on:

```bash
MILESTONES_MCP_TOKEN=… scripts/refresh_tools.py .build/out/Products/Release/milestones-mcp
```

## Support

help@getmilestones.app

## License

Apache License 2.0, see [LICENSE](LICENSE). The Milestones name and icon are not covered by it.
