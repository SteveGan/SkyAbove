# Publishing SkyAbove updates on GitHub

SkyAbove reads a [signed Sparkle feed](https://sparkle-project.org/documentation/publishing/) from `https://github.com/SteveGan/SkyAbove/releases/latest/download/appcast.xml`. [GitHub’s latest release link](https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases) directs installed apps to that release’s copy of the feed. The feed points to a versioned ZIP under the same tag.

Every stable release marked **Latest** needs both assets. A source push, a Git tag or GitHub’s automatic source archives alone cannot deliver an update. The first signed release makes the feed available. Users of builds that predate Sparkle must install an update-enabled build once.

## Signing setup

- Use a Developer ID Application certificate and a [notarytool Keychain profile](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) on the release Mac.
- Keep the original Sparkle private key in Keychain under account `com.stevegan.SkyAbove`. After `swift package resolve`, run `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account com.stevegan.SkyAbove -p` to check its public key against `SUPublicEDKey` in [Info.plist](../Packaging/Info.plist). Keep an encrypted backup of the private key outside the repository. Existing installs trust this key.
- For an independent fork, choose your own bundle identifier and GitHub Releases feed, then run `generate_keys --account <your-bundle-identifier>` once and set `SUPublicEDKey` to its public key before distributing builds.

## Test locally

Run `Scripts/test-updates.sh` on macOS with Xcode and Python 3. To test with your Apple Development identity, use `CODE_SIGN_IDENTITY="Apple Development" Scripts/test-updates.sh`. The script creates disposable app copies with a unique bundle ID and a temporary Ed25519 key. A local server simulates GitHub’s redirects for the latest feed and the tagged ZIP. It leaves the installed app and release key alone.

The test counts requests with automatic checking disabled, the feed unavailable, the current build installed and a newer build available. Only the newer build should produce a reminder. Sparkle’s command-line driver rejects altered metadata and a damaged archive, installs the valid build and verifies that no newer build remains.

## Prepare a release

1. Set a new `CFBundleShortVersionString` such as `1.1` and increase `CFBundleVersion` in [Info.plist](../Packaging/Info.plist). Sparkle compares the build number. Run `swift test -c release` and `Scripts/test-updates.sh`. Commit and push the tested source.
2. From the project root, run the following with your certificate name and profile. The Markdown file is optional.

   ```sh
   CODE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
   NOTARY_PROFILE="SkyAbove" Scripts/prepare-release.sh release-notes.md
   ```

   The script builds for Apple silicon only, submits the app to Apple for notarization, staples the ticket and signs the final ZIP and appcast. It verifies both signatures and checks that Sparkle marks the update as requiring arm64. It leaves publishing to you.

## Upload both assets

For version `1.1`, [draft a release](https://github.com/SteveGan/SkyAbove/releases/new) against the tested commit using tag `v1.1`. Upload both files from `build/releases/v1.1/` unchanged.

| Asset | Purpose |
| --- | --- |
| `appcast.xml` | Signed feed with the build number, release notes and exact download URL |
| `SkyAbove-1.1.zip` | Signed, notarized app for Apple silicon |

Include the [personal-use notice and credits](../NOTICE.md) in the release notes or link to them. Check the tag and both filenames before publishing. Leave **Pre-release** unchecked and select **Set as the latest release**. Editing the XML, renaming the ZIP or re-compressing it can break updates.

You can also publish directly with the GitHub CLI from the tested commit. This command creates the release immediately. Supply the same English release notes used during preparation.

```sh
version="$(plutil -extract CFBundleShortVersionString raw -o - Packaging/Info.plist)"
assets="build/releases/v$version"
gh release create "v$version" "$assets/appcast.xml" "$assets/SkyAbove-$version.zip" \
  --repo SteveGan/SkyAbove --target "$(git rev-parse HEAD)" --latest \
  --title "SkyAbove $version" --notes-file release-notes.md
```

## Verify the published update

From the project root, compare the public downloads with the exact files the signing script verified. These checks follow redirects without a GitHub login.

```sh
(
  set -eo pipefail
  version="$(plutil -extract CFBundleShortVersionString raw -o - Packaging/Info.plist)"
  assets="build/releases/v$version"
  feed="$(plutil -extract SUFeedURL raw -o - Packaging/Info.plist)"
  curl -fsSL "$feed" | cmp "$assets/appcast.xml" -
  url="$(xmllint --xpath 'string(/rss/channel/item/enclosure/@url)' "$assets/appcast.xml")"
  curl -fsSL "$url" | cmp "$assets/SkyAbove-$version.zip" -
)
```

Both comparisons should exit successfully with no output. Launch an older supported build and check for the update button next to **Save**. To check manually, right-click the **SkyAbove** title in the preview and choose **Check for Updates…**. Install the update, then confirm the version and build number after relaunch.
