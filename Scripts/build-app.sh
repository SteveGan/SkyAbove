#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# SwiftBuild can encode the deployment target as the SDK version, which
# makes AppKit render legacy controls even when building with a newer SDK.
minimum="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Packaging/Info.plist)"
sdk="$(xcrun --sdk macosx --show-sdk-version)"
build=(swift build -c release --arch arm64)
"${build[@]}" -Xlinker -platform_version -Xlinker macos -Xlinker "$minimum" -Xlinker "$sdk" \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks
bin="$("${build[@]}" --show-bin-path)"
out="${APP_OUTPUT_DIR:-$PWD/build}"
mkdir -p "$out"
temp="$(mktemp -d "${TMPDIR:-/tmp}/SkyAbove.XXXXXXXX")"
trap 'rm -rf "$temp"' EXIT
app="$temp/SkyAbove.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp "$bin/SkyAbove" "$app/Contents/MacOS/SkyAbove"
if [[ "$(xcrun lipo -archs "$app/Contents/MacOS/SkyAbove")" != arm64 ]]; then
    echo "Expected an arm64-only SkyAbove executable." >&2
    exit 1
fi
cp Packaging/Info.plist "$app/Contents/Info.plist"
cp Packaging/SkyAbove.icns "$app/Contents/Resources/"
cp NOTICE.md "$app/Contents/Resources/SkyAbove-Notice.md"
ditto "$bin/SkyAbove_SkyAbove.bundle" "$app/Contents/Resources/SkyAbove_SkyAbove.bundle"
framework="$app/Contents/Frameworks/Sparkle.framework"
# Thin Sparkle and its bundled helpers before signing the app.
ditto --arch arm64 "$bin/Sparkle.framework" "$framework"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE.txt"

# Bake local update-test settings into the signed bundle, never read them at runtime.
if [[ -n ${SPARKLE_FEED_URL:-} ]]; then
    plutil -replace SUFeedURL -string "$SPARKLE_FEED_URL" "$app/Contents/Info.plist"
fi
if [[ -n ${SPARKLE_PUBLIC_KEY:-} ]]; then
    plutil -replace SUPublicEDKey -string "$SPARKLE_PUBLIC_KEY" "$app/Contents/Info.plist"
fi
plutil -lint "$app/Contents/Info.plist"
xattr -cr "$app"

# Library validation needs a team ID, which an ad hoc development build lacks.
identity="${CODE_SIGN_IDENTITY:--}"
sign=(codesign --force --sign "$identity")
if [[ $identity != - ]]; then sign+=(--options runtime); fi
if [[ $identity == "Developer ID Application"* ]]; then sign+=(--timestamp); fi
# Sign from the inside out. Only the downloader has sandbox entitlements.
version="$framework/Versions/Current"
"${sign[@]}" "$version/XPCServices/Installer.xpc"
"${sign[@]}" --preserve-metadata=entitlements "$version/XPCServices/Downloader.xpc"
"${sign[@]}" "$version/Autoupdate"
"${sign[@]}" "$version/Updater.app"
"${sign[@]}" "$framework"
"${sign[@]}" "$app"
codesign --verify --deep --strict "$app"
if [[ -d "$out/SkyAbove.app" ]]; then
    if [[ $(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$out/SkyAbove.app/Contents/Info.plist") != com.stevegan.SkyAbove ]]; then
        echo "Destination contains an unrelated app. Set APP_OUTPUT_DIR to another directory." >&2
        exit 1
    fi
    mv "$out/SkyAbove.app" "$temp/previous.app"
fi
if ! mv "$app" "$out/SkyAbove.app"; then
    if [[ -d "$temp/previous.app" ]]; then mv "$temp/previous.app" "$out/SkyAbove.app"; fi
    exit 1
fi
printf 'Ready at %s/SkyAbove.app\n' "$out"
