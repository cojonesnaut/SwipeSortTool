# Releasing

Releases are published as GitHub releases. Each release carries two files:

- `SwipeSortTool-<version>.dmg`, the download.
- `appcast.xml`, the Sparkle feed. The app reads it from
  `https://github.com/cojonesnaut/SwipeSortTool/releases/latest/download/appcast.xml`,
  which always points at the newest release (set as `SUFeedURL` in [Info.plist](Info.plist)).

## The signing key

Sparkle updates are signed with an EdDSA key. The private key lives in the maintainer's login Keychain (item "Private key for signing Sparkle updates"). The public key is `SUPublicEDKey` in [Info.plist](Info.plist). **If the private key is lost, existing installs can never be updated again**, so back it up:

```bash
build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys -x sparkle-private-key.txt
```

Keep that file somewhere safe and private. Never commit it. To restore it on another Mac, use `generate_keys -f sparkle-private-key.txt`.

## Steps

1. Raise the version in the project's build settings:
   - `MARKETING_VERSION`: the version people see, such as `1.1.0`. The tag becomes `v1.1.0`.
   - `CURRENT_PROJECT_VERSION`: the build number. Sparkle compares this, so it must go up in every release.
2. Write the release notes: `ReleaseNotes/<version>.md` for GitHub (keep the install and `xattr` instructions) and `ReleaseNotes/<version>.html` for Sparkle's update window.
3. Commit and push.
4. Build, sign and publish:

   ```bash
   scripts/release.sh --publish
   ```

   Without `--publish` it only builds `dist/`, so you can check the DMG first. The script:
   - builds the Release configuration,
   - packs the app into a DMG,
   - downloads the current appcast and adds the new version to it, signed with your key,
   - with `--publish`, creates the GitHub release and uploads the DMG and appcast.

## Code signing

The app is ad-hoc signed (no Apple Developer ID), so it can't be notarized and people have to remove the quarantine flag once (see the [README](README.md#swipesorttool-cant-be-opened-or-is-damaged)). Because of that, [SwipeSortTool.entitlements](SwipeSortTool.entitlements) turns off library validation so the hardened runtime will load Sparkle.framework, which carries Sparkle's own Team ID.

If you later sign with a Developer ID: set the team and identity in the project, remove that entitlement, and notarize the DMG before uploading it. Sparkle accepts the change because updates stay signed with the same EdDSA key.
