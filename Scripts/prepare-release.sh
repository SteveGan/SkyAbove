#!/bin/bash
set -euo pipefail

fail() { printf '%s\n' "$1" >&2; exit 1; }
[[ $# -le 1 ]] || fail "Usage: $0 [release-notes.md]"
notes="${1:-}"
if [[ -n "$notes" ]]; then
    [[ -f "$notes" && "$notes" == *.md ]] || fail "Expected a Markdown release notes file."
    [[ "$notes" == /* ]] || notes="$PWD/$notes"
fi
cd "$(dirname "$0")/.."
[[ "${CODE_SIGN_IDENTITY:-}" == "Developer ID Application: "* ]] || fail "Set CODE_SIGN_IDENTITY to a Developer ID Application identity."
[[ -n "${NOTARY_PROFILE:-}" ]] || fail "Set NOTARY_PROFILE to a notarytool Keychain profile."

plist() { plutil -extract "$1" raw -o - Packaging/Info.plist; }
version="$(plist CFBundleShortVersionString)"
[[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || fail "Expected a numeric release version."
tag="v$version"
output="$PWD/build/releases/$tag"
[[ ! -e "$output" ]] || fail "Release already exists at $output"
account="$(plist CFBundleIdentifier)"
feed="$(plist SUFeedURL)"
[[ "$feed" =~ ^https://github\.com/[^/]+/[^/]+/releases/latest/download/appcast\.xml$ ]] || fail "Expected a GitHub Releases feed."
[[ "$(plist SURequireSignedFeed)" == true ]] || fail "Signed appcasts are required."
prefix="${feed%/latest/download/appcast.xml}/download/$tag/"

# Keep the development overrides and any earlier release assets out of this release.
unset SPARKLE_FEED_URL SPARKLE_PUBLIC_KEY
work="$(mktemp -d "${TMPDIR:-/tmp}/SkyAbove-release.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
app="$work/SkyAbove.app"
APP_OUTPUT_DIR="$work" Scripts/build-app.sh
tools="$PWD/.build/artifacts/sparkle/Sparkle/bin"
key="$("$tools/generate_keys" --account "$account" -p)"
[[ -n "$key" && "$key" == "$(plist SUPublicEDKey)" ]] || fail "The Sparkle public key does not match the release signing key."

# Apple notarizes the submitted ZIP's contents. Staple the app before signing the final ZIP.
ditto -c -k --sequesterRsrc --keepParent "$app" "$work/submission.zip"
xcrun notarytool submit "$work/submission.zip" --keychain-profile "$NOTARY_PROFILE" \
    --wait --no-progress --output-format plist > "$work/notary.plist"
plutil -p "$work/notary.plist"
[[ "$(plutil -extract status raw -o - "$work/notary.plist")" == Accepted ]] || fail "Apple did not accept this build."
xcrun stapler staple "$app"
xcrun stapler validate "$app"
codesign --verify --deep --strict "$app"

stage="$work/assets"
mkdir "$stage"
name="SkyAbove-$version"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/$name.zip"
if [[ -n "$notes" ]]; then cp "$notes" "$stage/$name.md"; fi
"$tools/generate_appcast" --account "$account" --embed-release-notes --download-url-prefix "$prefix" "$stage"
feedFile="$stage/appcast.xml"
"$tools/sign_update" --account "$account" --verify "$feedFile"
[[ "$(xmllint --xpath 'string(/rss/channel/item/*[local-name()="hardwareRequirements"])' "$feedFile")" == arm64 ]] || fail "Expected an Apple silicon update."
[[ "$(xmllint --xpath 'string(/rss/channel/item/enclosure/@url)' "$feedFile")" == "$prefix$name.zip" ]] || fail "Unexpected update URL."
signature="$(xmllint --xpath 'string(/rss/channel/item/enclosure/@*[local-name()="edSignature"])' "$feedFile")"
"$tools/sign_update" --account "$account" --verify "$stage/$name.zip" "$signature"

mkdir -p "$(dirname "$output")"
mkdir "$output"
mv "$stage/$name.zip" "$feedFile" "$output/"
printf 'Ready for GitHub Release %s in %s\n' "$tag" "$output"
