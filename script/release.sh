#!/usr/bin/env bash
set -euo pipefail

# Produces the actual Developer-ID-signed, notarized DMG. Development builds
# intentionally stay in build_and_run.sh and must never be mistaken for this.

APP_NAME="Keeb Shelf"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$ROOT_DIR/KeyboardManager.xcodeproj"
SCHEME="KeyboardManager"
RELEASE_ROOT="$ROOT_DIR/.release"
ARCHIVE_PATH="$RELEASE_ROOT/$APP_NAME.xcarchive"
EXPORT_APP="$ARCHIVE_PATH/Products/Applications/$APP_NAME.app"
DIST_DIR="$ROOT_DIR/dist/release"
STAGING_DIR=""

DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to the Apple Developer Team ID.}"
# Fingerprint selects G2 when Developer ID certificates share a name.
SIGNING_IDENTITY="${SIGNING_IDENTITY:-D548540E7FE1BD9B3C4518CC02D8786E1BFEB885}"

cleanup() {
  [[ -z "$STAGING_DIR" ]] || rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

require_tool() {
  command -v "$1" >/dev/null || {
    echo "Required tool is missing: $1" >&2
    exit 2
  }
}

for tool in xcodebuild codesign ditto hdiutil xcrun shasum; do
  require_tool "$tool"
done

NOTARY_ARGS=()
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  NOTARY_ARGS=(--keychain-profile "$NOTARY_PROFILE")
elif [[ -n "${NOTARY_API_KEY_PATH:-}" && -n "${NOTARY_KEY_ID:-}" && -n "${NOTARY_ISSUER_ID:-}" ]]; then
  NOTARY_ARGS=(--key "$NOTARY_API_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")
else
  echo "Set NOTARY_PROFILE or NOTARY_API_KEY_PATH, NOTARY_KEY_ID and NOTARY_ISSUER_ID." >&2
  exit 2
fi

IDENTITIES="$(security find-identity -v -p codesigning)"
[[ "$IDENTITIES" == *"$SIGNING_IDENTITY"* ]] || {
  echo "Developer ID signing identity unavailable: $SIGNING_IDENTITY" >&2
  exit 1
}

mkdir -p "$RELEASE_ROOT" "$DIST_DIR"
rm -rf "$ARCHIVE_PATH"

xcodebuild archive \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE_PATH" \
  CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
  CODE_SIGN_IDENTITY="$SIGNING_IDENTITY" \
  OTHER_CODE_SIGN_FLAGS='--timestamp' \
  ENABLE_HARDENED_RUNTIME=YES \
  ARCHS='arm64 x86_64' \
  ONLY_ACTIVE_ARCH=NO

[[ -d "$EXPORT_APP" ]] || {
  echo "Archive did not contain $APP_NAME.app." >&2
  exit 1
}

codesign --verify --deep --strict --verbose=2 "$EXPORT_APP"
"$ROOT_DIR/script/verify_universal.sh" "$EXPORT_APP/Contents/MacOS/$APP_NAME"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$EXPORT_APP/Contents/Info.plist")"
DMG_PATH="$DIST_DIR/Keeb-Shelf-$VERSION-universal.dmg"
SHA_PATH="$DMG_PATH.sha256"
STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/keyboard-manager-release.XXXXXX")"

# Staple the app before packaging so the delivered bundle carries its own ticket.
APP_ZIP="$RELEASE_ROOT/Keeb-Shelf-$VERSION-notarization.zip"
ditto -c -k --keepParent "$EXPORT_APP" "$APP_ZIP"
xcrun notarytool submit "$APP_ZIP" "${NOTARY_ARGS[@]}" --wait
xcrun stapler staple "$EXPORT_APP"
xcrun stapler validate "$EXPORT_APP"

ditto "$EXPORT_APP" "$STAGING_DIR/$APP_NAME.app"
ln -s /Applications "$STAGING_DIR/Applications"
rm -f "$DMG_PATH" "$SHA_PATH"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING_DIR" -format UDZO -ov "$DMG_PATH"
codesign --force --sign "$SIGNING_IDENTITY" --timestamp "$DMG_PATH"

xcrun notarytool submit "$DMG_PATH" "${NOTARY_ARGS[@]}" --wait
xcrun stapler staple "$DMG_PATH"
"$ROOT_DIR/script/verify_release.sh" "$DMG_PATH" --require-notarization
(cd "$DIST_DIR" && shasum -a 256 "$(basename "$DMG_PATH")") > "$SHA_PATH"

echo "$DMG_PATH"
echo "$SHA_PATH"
