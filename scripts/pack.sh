#!/bin/bash
# Builds dist/Milestones.mcpb: the helper (universal, signed), manifest.json
# and the icon, zipped with the manifest at the root.
#
#   scripts/pack.sh
#       Ad-hoc signed, for trying on this Mac only.
#   SIGN_IDENTITY="Developer ID Application: …" NOTARY_PROFILE=<profile> scripts/pack.sh
#       Signed with the hardened runtime and notarized: the one to publish.
#       NOTARY_PROFILE is a keychain profile made with `xcrun notarytool store-credentials`.
set -euo pipefail

cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

swift build -c release --arch arm64 --arch x86_64
binary=.build/out/Products/Release/milestones-mcp
[ -x "$binary" ] || binary=.build/apple/Products/Release/milestones-mcp

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/server" dist
cp bundle/manifest.json bundle/icon.png "$stage/"
cp "$binary" "$stage/server/milestones-mcp"
chmod 755 "$stage/server/milestones-mcp"

version=$(/usr/bin/python3 -c 'import json; print(json.load(open("bundle/manifest.json"))["version"])')
helper_version=$("$stage/server/milestones-mcp" --version | awk '{print $2}')
if [ "$version" != "$helper_version" ]; then
    echo "manifest.json says $version but the helper says $helper_version" >&2
    exit 1
fi

if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --options runtime --timestamp --identifier app.getmilestones.mcp \
        --sign "$SIGN_IDENTITY" "$stage/server/milestones-mcp"
else
    echo "warning: ad-hoc signed; set SIGN_IDENTITY to a Developer ID to publish" >&2
    codesign --force --sign - --identifier app.getmilestones.mcp "$stage/server/milestones-mcp"
fi
codesign --verify --strict "$stage/server/milestones-mcp"

if [ -n "${NOTARY_PROFILE:-}" ]; then
    [ -n "${SIGN_IDENTITY:-}" ] || { echo "notarizing needs SIGN_IDENTITY" >&2; exit 1; }
    submission=$(mktemp -d)/milestones-mcp.zip
    ditto -c -k --keepParent "$stage/server/milestones-mcp" "$submission"
    xcrun notarytool submit "$submission" --keychain-profile "$NOTARY_PROFILE" --wait
fi

# Every field Claude needs, and the entry point where the manifest says.
/usr/bin/python3 - "$stage" <<'EOF'
import json, os, sys
stage = sys.argv[1]
m = json.load(open(os.path.join(stage, "manifest.json")))
for key in ("manifest_version", "name", "version", "description", "author", "server"):
    assert key in m, f"manifest.json lacks {key}"
entry = os.path.join(stage, m["server"]["entry_point"])
assert os.access(entry, os.X_OK), f"{entry} isn't executable"
assert os.path.exists(os.path.join(stage, m["icon"])), "icon missing"
assert m["tools"], "tools list is empty: run scripts/refresh_tools.py"
EOF

rm -f dist/Milestones.mcpb
(cd "$stage" && zip -q -X -r - .) > dist/Milestones.mcpb
echo "dist/Milestones.mcpb ($version, $(du -h dist/Milestones.mcpb | cut -f1))"
