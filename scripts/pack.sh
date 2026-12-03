#!/bin/bash
# Builds dist/Milestones.mcpb: the helper app (milestones-mcp.app, universal),
# manifest.json and the icon, zipped with the manifest at the root.
#
#   scripts/pack.sh
#       Ad-hoc signed, for trying on this Mac only.
#   NOTARY_PROFILE=<profile> scripts/pack.sh --release
#       Archived and exported by Xcode with the team's cloud-managed
#       Developer ID (as the Setapp build is; Xcode must be signed in to the
#       team), notarized and stapled: the one to publish. NOTARY_PROFILE is a
#       notarytool keychain profile; it defaults to APPLE_NOTARY_KEYCHAIN_PROFILE.
#
# The helper is an app only so Xcode's export can sign it: Claude Desktop runs
# its executable directly, and it shows no window or Dock icon.
set -euo pipefail

cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
release=false
[ "${1:-}" = "--release" ] && release=true

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
project=HelperApp/MilestonesMCP.xcodeproj

if $release; then
    profile="${NOTARY_PROFILE:-${APPLE_NOTARY_KEYCHAIN_PROFILE:-}}"
    [ -n "$profile" ] || { echo "set NOTARY_PROFILE to a notarytool keychain profile" >&2; exit 1; }
    xcodebuild archive -project "$project" -scheme milestones-mcp -configuration Release \
        -destination 'generic/platform=macOS' -archivePath "$work/helper.xcarchive" \
        -derivedDataPath "$work/dd" -allowProvisioningUpdates ONLY_ACTIVE_ARCH=NO -quiet
    cat > "$work/ExportOptions.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>developer-id</string>
  <key>signingStyle</key>
  <string>automatic</string>
  <key>teamID</key>
  <string>2HZ9Q3F767</string>
  <key>destination</key>
  <string>export</string>
</dict>
</plist>
EOF
    xcodebuild -exportArchive -archivePath "$work/helper.xcarchive" -exportPath "$work/export" \
        -exportOptionsPlist "$work/ExportOptions.plist" -allowProvisioningUpdates -quiet
    app="$work/export/milestones-mcp.app"
    signature=$(codesign -dvv "$app" 2>&1)
    [[ "$signature" == *"Authority=Developer ID Application"* ]] \
        || { echo "the export isn't signed with a Developer ID" >&2; exit 1; }
    ditto -c -k --keepParent "$app" "$work/notary.zip"
    xcrun notarytool submit "$work/notary.zip" --keychain-profile "$profile" --wait
    xcrun stapler staple "$app"
    spctl -a -t exec -vv "$app"
else
    xcodebuild build -project "$project" -scheme milestones-mcp -configuration Release \
        -derivedDataPath "$work/dd" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO -quiet
    app="$work/dd/Build/Products/Release/milestones-mcp.app"
    echo "warning: ad-hoc signed, for this Mac only; pass --release to publish" >&2
    codesign --force --sign - "$app"
fi
codesign --verify --strict --deep "$app"

stage="$work/stage"
mkdir -p "$stage/server" dist
cp bundle/manifest.json bundle/icon.png "$stage/"
ditto "$app" "$stage/server/milestones-mcp.app"

version=$(/usr/bin/python3 -c 'import json; print(json.load(open("bundle/manifest.json"))["version"])')
helper_version=$("$stage/server/milestones-mcp.app/Contents/MacOS/milestones-mcp" --version | awk '{print $2}')
if [ "$version" != "$helper_version" ]; then
    echo "manifest.json says $version but the helper says $helper_version" >&2
    exit 1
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
assert m["server"]["mcp_config"]["command"] == "${__dirname}/" + m["server"]["entry_point"], "command and entry_point differ"
assert os.path.exists(os.path.join(stage, m["icon"])), "icon missing"
assert m["tools"], "tools list is empty: run scripts/refresh_tools.py"
EOF

name=Milestones.mcpb
$release || name=Milestones-local.mcpb
rm -f "dist/$name"
(cd "$stage" && zip -q -X -r -y - .) > "dist/$name"
echo "dist/$name ($version, $(du -h "dist/$name" | cut -f1))"
