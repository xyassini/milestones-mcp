# Milestones for Claude Desktop

`Milestones.mcpb` gives Claude Desktop (and Cowork) the Milestones tools with no Node.js and no JSON editing. It holds a small helper, `milestones-mcp`, that Claude starts as a local stdio server; the helper forwards every message to the MCP server the Milestones Mac app runs on `127.0.0.1`.

This folder is not part of the app and never ships inside it: the bundle is downloaded from getmilestones.app, signed with the Developer ID and notarized. The App Store and Setapp builds only link to it (MIL-21, `docs/mcp-clients/`).

## Layout

- `Sources/MilestonesBridge`: the forwarding logic (`Bridge`), the HTTP client and the app launcher.
- `Sources/milestones-mcp`: the command-line entry point.
- `Tests/MilestonesBridgeTests`: the bridge against a fake server.
- `bundle/manifest.json`, `bundle/icon.png`: the MCPB manifest (v0.3) and its icon.
- `scripts/pack.sh`: builds `dist/Milestones.mcpb`.
- `scripts/refresh_tools.py`: rewrites the manifest's tool list from a running server.

## What the helper does

- Reads one JSON-RPC message per line on stdin and POSTs it to `http://127.0.0.1:<port>/mcp` with `Authorization: Bearer $MILESTONES_MCP_TOKEN`, then writes each answer (JSON or server-sent events) as one line on stdout. Logs go to stderr and never include the token.
- Finds the port by trying 7842 to 7852: the app's server is the one that answers a ping without a session with "missing MCP-Session-Id", which it says only after the token passed. `MILESTONES_MCP_PORT` (the bundle's Port setting, 0 by default) skips the search.
- Starts Milestones in the background (`open -g -b`, the App Store build, then Setapp) when nothing answers and it isn't running, and waits up to 10 s.
- Keeps the session and opens a new one by itself when the app has dropped it (an app restart, an hour idle) or moved to another port.
- Answers a request it couldn't deliver with a JSON-RPC error in words: no token, token not accepted, server off in Settings, Milestones not installed.
- Ends the session with `DELETE` when stdin closes.

## Build and test

```bash
swift test
```

```bash
scripts/pack.sh
```

The default build is ad-hoc signed and runs only on the Mac that built it. To publish:

```bash
SIGN_IDENTITY="Developer ID Application: …" NOTARY_PROFILE=milestones-notary scripts/pack.sh
```

`NOTARY_PROFILE` is a keychain profile saved with `xcrun notarytool store-credentials`. Bump `version` in `bundle/manifest.json` and in `Sources/milestones-mcp/main.swift` together (the pack script checks they match).

When the app's tools change, refresh the manifest with the app open and the server on:

```bash
MILESTONES_MCP_TOKEN=… scripts/refresh_tools.py .build/out/Products/Release/milestones-mcp
```
