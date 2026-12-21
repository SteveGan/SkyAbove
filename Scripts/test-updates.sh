#!/bin/bash
# Exercise the installed Sparkle framework on disposable app copies only.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/SkyAbove-tests.XXXXXXXX")"
identifier="com.stevegan.SkyAbove.tests.$(uuidgen)"
cleanup() {
    if [[ -n ${server:-} ]]; then
        kill "$server" 2>/dev/null || true
        wait "$server" 2>/dev/null || true
    fi
    defaults delete "$identifier" 2>/dev/null || true
    rm -rf "$work"
}
trap cleanup EXIT
version="99.1"
feed="$(plutil -extract SUFeedURL raw -o - Packaging/Info.plist)"
[[ "$feed" =~ ^https://github\.com/[^/]+/[^/]+/releases/latest/download/appcast\.xml$ ]]
releases="${feed%/latest/download/appcast.xml}"
mkdir "$work/feed"
python3 -u - "$work/feed" "${releases#https://github.com}" "$version" > "$work/url" <<'PY' &
import http.server, os, sys
os.chdir(sys.argv[1])
# Model GitHub's latest-to-tag redirect and the redirects to release assets.
releases, version = sys.argv[2:]
tagged = f"{releases}/download/v{version}"
archive = f"SkyAbove-{version}.zip"
redirects = {
    f"{releases}/latest/download/appcast.xml": f"{tagged}/appcast.xml",
    f"{tagged}/appcast.xml": "/appcast.xml",
    f"{tagged}/{archive}": f"/{archive}",
}
class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        target = redirects.get(self.path.split("?")[0])
        if target is None:
            return super().do_GET()
        self.send_response(302)
        self.send_header("Location", target)
        self.end_headers()

    def log_request(self, code="-", size="-"):
        if self.path.split("?")[0] == "/appcast.xml":
            with open("../requests", "a") as log:
                print(int(code), file=log)
        super().log_request(code, size)
server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
print(f"http://127.0.0.1:{server.server_port}{releases}")
server.serve_forever()
PY
server=$!
for i in {1..100}; do [[ -s "$work/url" ]] && break; sleep 0.05; done
[[ -s "$work/url" ]]
url="$(cat "$work/url")"
prefix="$url/download/v$version/"

# Only the ephemeral test key signs these updates. Never read a release private key.
key="$(swift -e 'import CryptoKit; import Foundation; let key = Curve25519.Signing.PrivateKey(); print(key.rawRepresentation.base64EncodedString(), key.publicKey.rawRepresentation.base64EncodedString())')"
SPARKLE_FEED_URL="$url/latest/download/appcast.xml" SPARKLE_PUBLIC_KEY="${key#* }" \
    APP_OUTPUT_DIR="$work/current" Scripts/build-app.sh
tools="$PWD/.build/artifacts/sparkle/Sparkle/bin"
current="$work/current/SkyAbove.app"
next="$work/next/SkyAbove.app"
plist="Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$identifier" "$current/$plist"
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" "$current"
ditto "$current" "$next"
build="$(plutil -extract CFBundleVersion raw -o - "$current/$plist")"
plutil -replace CFBundleVersion -string "$((build + 1))" "$next/$plist"
plutil -replace CFBundleShortVersionString -string "$version" "$next/$plist"
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" "$next"
name="SkyAbove-$version"
zip="$work/feed/$name.zip"
ditto -c -k --sequesterRsrc --keepParent "$next" "$zip"
echo 'Test update' > "$work/feed/$name.md"
echo "${key%% *}" | "$tools/generate_appcast" --ed-key-file - --download-url-prefix "$prefix" --embed-release-notes "$work/feed"
unset key
[[ "$(xmllint --xpath 'string(/rss/channel/item/*[local-name()="hardwareRequirements"])' "$work/feed/appcast.xml")" == arm64 ]]
[[ "$(xmllint --xpath 'string(/rss/channel/item/enclosure/@url)' "$work/feed/appcast.xml")" == "$prefix$name.zip" ]]

# Check each launch against the real updater, including the exact request count.
probe="$work/probe/SkyAbove.app"
ditto "$current" "$probe"
swiftc -swift-version 6 -parse-as-library -F "$probe/Contents/Frameworks" \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    Sources/SkyAbove/App/AppUpdates.swift Tests/UpdateProbe/UpdateProbe.swift \
    -o "$probe/Contents/MacOS/SkyAbove"
launch_probe() {
    : > "$work/requests"
    "$probe/Contents/MacOS/SkyAbove" "$1"
    if [[ "$(cat "$work/requests")" != "$2" ]]; then
        echo "Unexpected appcast responses for $1: $(cat "$work/requests")" >&2
        exit 1
    fi
}
plutil -replace CFBundleVersion -string "$((build + 1))" "$probe/$plist"
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" "$probe"
launch_probe disabled ""
mv "$work/feed/appcast.xml" "$work/original.xml"
launch_probe unavailable 404
mv "$work/original.xml" "$work/feed/appcast.xml"
launch_probe current 200
plutil -replace CFBundleVersion -string "$build" "$probe/$plist"
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" "$probe"
launch_probe available 200

# The SwiftPM distribution includes the CLI sources but not the CLI executable.
ditto "$current/Contents/Frameworks/Sparkle.framework" "$work/Sparkle.framework"
xcrun clang -fobjc-arc -fblocks -DSPU_OBJC_DIRECT_MEMBERS= -DSPU_OBJC_DIRECT= \
    -F"$work" -framework Sparkle -framework Cocoa -Wl,-rpath,"$work" \
    .build/checkouts/Sparkle/sparkle-cli/*.m -o "$work/sparkle"
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" "$work/sparkle"
check() {
    local status=0
    "$work/sparkle" --verbose --user-agent-name SkyAboveUpdateTest "$2" "$current" || status=$?
    if [[ $status != "$1" ]]; then
        echo "Sparkle $2 returned $status, expected $1" >&2
        exit 1
    fi
}
check 0 --probe
cp "$work/feed/appcast.xml" "$work/original.xml"
sed -i '' 's/Test update/Changed update/' "$work/feed/appcast.xml"
check 1 --probe
mv "$work/original.xml" "$work/feed/appcast.xml"
cp "$zip" "$work/original.zip"
printf 'bad!' | dd of="$zip" bs=1 conv=notrunc 2>/dev/null
check 1 --check-immediately
[[ "$(plutil -extract CFBundleVersion raw -o - "$current/$plist")" == "$build" ]]
mv "$work/original.zip" "$zip"
# The installer helper exits asynchronously after rejecting the bad archive.
sleep 2
check 0 --check-immediately
[[ "$(plutil -extract CFBundleVersion raw -o - "$current/$plist")" == "$((build + 1))" ]]
codesign --verify --deep --strict "$current"
check 4 --probe
echo "Passed Sparkle update from build $build to $((build + 1))."
