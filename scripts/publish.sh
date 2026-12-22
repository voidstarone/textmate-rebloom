#!/bin/bash
set -euo pipefail

# ── Configuration ────────────────────────────────────────────────────
APP_NAME="TextMate Rebloom"
FILE_NAME="TextMate-Rebloom"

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
TGZ_PATH="$BUILD_DIR/$FILE_NAME-$VERSION.tar.gz"

if [ ! -f "$TGZ_PATH" ]; then
  echo "ERROR: $TGZ_PATH not found. Run make package to build, sign and notarize first."
  exit 1
fi

if ! command -v gh &>/dev/null; then
  echo "ERROR: gh CLI not found"
  echo "       $TGZ_PATH was created but the release was not published."
  exit 1
fi

TGZ_SHA=$(shasum -a 256 "$TGZ_PATH" | awk '{print $1}')

if [ -n "$EDGE" ]; then
  REMOTE="${REMOTE:-origin}" # the branch can be new
else
  UPSTREAM=$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}')
  REMOTE="${UPSTREAM%%/*}"
fi

# ── Push branch and tag ──────────────────────────────────────────────
echo "==> Pushing branch and tag"
git push "$REMOTE" HEAD
git push "$REMOTE" "$GIT_TAG"

# ── GitHub Release ───────────────────────────────────────────────────
echo "==> Publishing GitHub release"
if gh release view "$GIT_TAG" &>/dev/null; then
  gh release upload "$GIT_TAG" "$TGZ_PATH" --clobber
elif [ -n "$EDGE" ]; then
  gh release create "$GIT_TAG" "$TGZ_PATH" \
    --title "$APP_NAME $VERSION" \
    --prerelease --latest=false --verify-tag --notes-from-tag
else
  gh release create "$GIT_TAG" "$TGZ_PATH" \
    --title "$APP_NAME $VERSION" \
    --generate-notes
fi

# ── Update Homebrew tap ──────────────────────────────────────────────
HOMEBREW_TAP="${HOMEBREW_TAP:-$HOME/code/homebrew-textmate}"
CASK_FILE="$HOMEBREW_TAP/Casks/textmate.rb"

if [ -n "$EDGE" ]; then
  echo "==> Homebrew cask is left alone, as this is an experimental release"
elif [ -f "$CASK_FILE" ]; then
  echo "==> Updating Homebrew cask"
  sed -i '' "s/version \".*\"/version \"$VERSION\"/" "$CASK_FILE"
  sed -i '' "s/sha256 \".*\"/sha256 \"$TGZ_SHA\"/" "$CASK_FILE"
  git -C "$HOMEBREW_TAP" add Casks/textmate.rb
  git -C "$HOMEBREW_TAP" commit -m "Update TextMate to $VERSION"
  git -C "$HOMEBREW_TAP" push
else
  echo "WARNING: cask not found at $CASK_FILE — skipping tap update"
fi

# ── Done ─────────────────────────────────────────────────────────────
echo ""
echo "Published: $TGZ_PATH"
echo "  Version: $VERSION"
echo "  SHA256:  $TGZ_SHA"
