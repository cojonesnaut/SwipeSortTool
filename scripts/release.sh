#!/bin/bash
# Builds a release of SwipeSortTool: a DMG plus a Sparkle appcast signed with the EdDSA key in
# your login keychain, both written to dist/.
#
# Usage:
#   scripts/release.sh             build dist/SwipeSortTool-<version>.dmg and dist/appcast.xml
#   scripts/release.sh --publish   also create the GitHub release v<version> and upload both
#
# Before running: raise MARKETING_VERSION and CURRENT_PROJECT_VERSION in the project (Sparkle
# compares CURRENT_PROJECT_VERSION), and write ReleaseNotes/<version>.md and .html.
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="cojonesnaut/SwipeSortTool"
APP_NAME="SwipeSortTool"
DERIVED="build"
DIST="dist"
SPARKLE_BIN="$DERIVED/SourcePackages/artifacts/sparkle/Sparkle/bin"

echo "==> Building Release"
# A generic destination builds for both Apple silicon and Intel.
xcodebuild -project "$APP_NAME.xcodeproj" -scheme "$APP_NAME" -configuration Release \
    -destination "generic/platform=macOS" -derivedDataPath "$DERIVED" clean build 2>&1 \
    | grep -E "error:|BUILD" || true

APP="$DERIVED/Build/Products/Release/$APP_NAME.app"
[[ -d "$APP" ]] || { echo "Build failed: no $APP" >&2; exit 1; }
codesign --verify --deep --strict "$APP"
# Debugging information holds the paths of the source, and with them the name of this Mac's user.
# Release builds strip it; this makes sure none of it goes out.
if grep -rqaF "$HOME" "$APP"; then
    echo "Not released: the app contains paths from $HOME" >&2
    exit 1
fi

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")
TAG="v$VERSION"
DMG="$DIST/$APP_NAME-$VERSION.dmg"
echo "==> $APP_NAME $VERSION ($BUILD)"

rm -rf "$DIST"
mkdir -p "$DIST"

echo "==> Making $DMG"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

# Sparkle embeds release notes that sit next to the archive with the same name.
if [[ -f "ReleaseNotes/$VERSION.html" ]]; then
    cp "ReleaseNotes/$VERSION.html" "$DIST/$APP_NAME-$VERSION.html"
fi

echo "==> Generating appcast"
# Start from the published appcast so earlier versions stay listed in it.
curl -fsSL "https://github.com/$REPO/releases/latest/download/appcast.xml" -o "$DIST/appcast.xml" 2>/dev/null \
    || rm -f "$DIST/appcast.xml"
"$SPARKLE_BIN/generate_appcast" \
    --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" \
    --embed-release-notes \
    "$DIST"
rm -f "$DIST/$APP_NAME-$VERSION.html"

echo "==> Done:"
ls -lh "$DIST"

if [[ "${1:-}" == "--publish" ]]; then
    NOTES="ReleaseNotes/$VERSION.md"
    [[ -f "$NOTES" ]] || { echo "Missing $NOTES" >&2; exit 1; }
    echo "==> Publishing $TAG to github.com/$REPO"
    gh release create "$TAG" "$DMG" "$DIST/appcast.xml" \
        --repo "$REPO" --title "$APP_NAME $VERSION" --notes-file "$NOTES" --latest
fi
