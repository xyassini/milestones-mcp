#!/usr/bin/env python3
"""Rewrites the `tools` list in bundle/manifest.json from a running
Milestones server, through the helper, so the list Claude shows before
install matches the app. Needs the app open with the MCP server on and
MILESTONES_MCP_TOKEN set.

    MILESTONES_MCP_TOKEN=... scripts/refresh_tools.py .build/out/Products/Release/milestones-mcp

(Any build of the helper works: `swift build`, or the app inside a packed bundle.)
"""
import json
import pathlib
import re
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parent.parent
helper = sys.argv[1]
messages = [
    {"jsonrpc": "2.0", "id": 0, "method": "initialize",
     "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "refresh-tools", "version": "1"}}},
    {"jsonrpc": "2.0", "method": "notifications/initialized"},
    {"jsonrpc": "2.0", "id": 1, "method": "tools/list"},
]
run = subprocess.run([helper], input="".join(json.dumps(m) + "\n" for m in messages),
                     capture_output=True, text=True, timeout=60)
replies = {}
for line in run.stdout.splitlines():
    reply = json.loads(line)
    replies[reply.get("id")] = reply
if "result" not in replies.get(1, {}):
    sys.exit(f"tools/list failed: {replies.get(1) or run.stderr}")


def first_sentence(text):
    text = " ".join(text.split())
    match = re.match(r"(.+?[.!?])(\s|$)", text)
    return match.group(1) if match else text


tools = [{"name": t["name"], "description": first_sentence(t.get("description", ""))}
         for t in sorted(replies[1]["result"]["tools"], key=lambda t: t["name"])]
path = root / "bundle" / "manifest.json"
manifest = json.loads(path.read_text())
manifest["tools"] = tools
path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
print(f"{len(tools)} tools written to {path}")
