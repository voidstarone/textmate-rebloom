#!/bin/bash
set -euo pipefail

# ── Configuration ────────────────────────────────────────────────────
APP_NAME="TextMate Rebloom"
FILE_NAME="TextMate-Rebloom"
IDENTITY="Developer ID Application"
# Notarization credentials. Prefer a keychain profile (xcrun notarytool
# store-credentials <name>): a password on notarytool's command line is
# visible to other local users in ps while it runs.
if [ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]; then
  NOTARY_AUTH=(--keychain-profile "$NOTARY_KEYCHAIN_PROFILE")
else
  NOTARY_TEAM_ID="${NOTARY_TEAM_ID:?Set NOTARY_KEYCHAIN_PROFILE, or NOTARY_TEAM_ID to your Apple team ID}"
  NOTARY_APPLE_ID="${NOTARY_APPLE_ID:?Set NOTARY_KEYCHAIN_PROFILE, or NOTARY_APPLE_ID to your Apple ID email}"
  NOTARY_PASSWORD="${NOTARY_PASSWORD:?Set NOTARY_KEYCHAIN_PROFILE, or NOTARY_PASSWORD (app-specific password from appleid.apple.com)}"
  NOTARY_AUTH=(--apple-id "$NOTARY_APPLE_ID" --team-id "$NOTARY_TEAM_ID" --password "$NOTARY_PASSWORD")
fi

GIT_TAG=$(git describe --tags --exact-match 2>/dev/null || true)
if [ -z "$GIT_TAG" ]; then
  echo "ERROR: HEAD is not tagged. Run make package [patch|minor] to prepare a release tag."
  exit 1
fi
# A tag like edge-1.1.0.7 is for an experimental release, which is built by “make edge”
if [[ "$GIT_TAG" == edge-* ]]; then
  EDGE=1
  VERSION="${GIT_TAG#edge-}"
  APP_NAME="$APP_NAME Edge"
  FILE_NAME="$FILE_NAME-Edge"
  BUILD_DIR="build-edge"
else
  EDGE=
  VERSION="${GIT_TAG#v}"
  BUILD_DIR="build-release"
fi
APP_PATH="$BUILD_DIR/Applications/TextMate/TextMate.app"

# ── Build ────────────────────────────────────────────────────────────
echo "==> Building release (v$VERSION)"
if [ -n "$EDGE" ]; then
  make edge CS_IDENTITY="$IDENTITY"
else
  make release CS_IDENTITY="$IDENTITY"
fi

if [ ! -d "$APP_PATH" ]; then
  echo "ERROR: $APP_PATH not found after build"
  exit 1
fi

BUILT_VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP_PATH/Contents/Info.plist")
if [ "$BUILT_VERSION" != "$VERSION" ]; then
  echo "ERROR: the app has version $BUILT_VERSION, but the tag is $GIT_TAG"
  exit 1
fi

# ── Verify signature ────────────────────────────────────────────────
echo "==> Verifying code signature"
codesign --verify --deep --strict "$APP_PATH"
echo "    Signature OK"

# ── Notarize ─────────────────────────────────────────────────────────
echo "==> Creating zip for notarization"
NOTARIZE_ZIP="$BUILD_DIR/$FILE_NAME-$VERSION-notarize.zip"
ditto -c -k --keepParent "$APP_PATH" "$NOTARIZE_ZIP"

echo "==> Submitting for notarization (this may take a few minutes)"
NOTARY_OUTPUT=$(xcrun notarytool submit "$NOTARIZE_ZIP" "${NOTARY_AUTH[@]}" --wait 2>&1) || true
echo "$NOTARY_OUTPUT"

NOTARY_ID=$(echo "$NOTARY_OUTPUT" | grep "  id:" | head -1 | awk '{print $2}')

if ! echo "$NOTARY_OUTPUT" | grep -q "status: Accepted"; then
  echo ""
  echo "Notarization failed. Fetching log..."
  if [ -n "$NOTARY_ID" ]; then
    xcrun notarytool log "$NOTARY_ID" "${NOTARY_AUTH[@]}" 2>&1 || true
  fi
  exit 1
fi

rm -f "$NOTARIZE_ZIP"

# ── Staple ───────────────────────────────────────────────────────────
echo "==> Stapling notarization ticket"
xcrun stapler staple "$APP_PATH"

# ── Package as .tar.gz ───────────────────────────────────────────────
TGZ_PATH="$BUILD_DIR/$FILE_NAME-$VERSION.tar.gz"
echo "==> Creating $TGZ_PATH"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP_PATH" "$STAGE/$APP_NAME.app" # the bundle's file name is not part of its signature
tar -czf "$TGZ_PATH" -C "$STAGE" "$APP_NAME.app"

TGZ_SHA=$(shasum -a 256 "$TGZ_PATH" | awk '{print $1}')

# ── Done ─────────────────────────────────────────────────────────────
echo ""
echo "Done! Signed & notarized: $TGZ_PATH"
echo "  Version: $VERSION"
echo "  SHA256:  $TGZ_SHA"
echo ""
echo "Next step: run make publish to push the tag and publish the release."
