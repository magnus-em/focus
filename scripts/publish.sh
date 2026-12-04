#!/bin/bash
# publish.sh — One-command build, sign, notarize, and publish Focus.dmg to GitHub Releases.
#
# After running this, anyone can download the newest Focus from one permanent link:
#   https://github.com/magnus-em/focus/releases/latest/download/Focus.dmg
# And every existing Mac running Focus automatically sees the in-app update.
#
# Usage:
#   VERSION=2.0.0 ./scripts/publish.sh
#   VERSION=2.0.1 NOTARY_PROFILE=focus-notary ./scripts/publish.sh
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-2.0.0}"
TAG="v$VERSION"
NOTES="${NOTES:-Focus $VERSION — standalone macOS focus workspace with Circle social Pods, automatic screen verification, and workflow presets.}"

if ! command -v gh >/dev/null 2>&1; then
    echo "error: GitHub CLI (gh) not found. Install with: brew install gh" >&2
    exit 1
fi

VERSION="$VERSION" ./scripts/release.sh

OUT_DIR="$PWD/.build/release-dist.noindex"
DMG="$OUT_DIR/Focus.dmg"
SUMS="$OUT_DIR/SHA256SUMS.txt"

echo "── Publishing $TAG to GitHub Releases ──"
if gh release view "$TAG" >/dev/null 2>&1; then
    gh release upload "$TAG" "$DMG" "$SUMS" --clobber
else
    gh release create "$TAG" "$DMG" "$SUMS" \
        --title "Focus $VERSION" \
        --notes "$NOTES"
fi

echo ""
echo "── Live download link for your brother & friends ──"
echo "https://github.com/magnus-em/focus/releases/latest/download/Focus.dmg"
SOCIAL_URL="${FOCUS_SOCIAL_URL:-$(grep -v '^[[:space:]]*#' config/social-url.txt 2>/dev/null | tr -d '[:space:]' || true)}"
if [ -n "$SOCIAL_URL" ]; then
    echo "Invite landing page: $SOCIAL_URL/download"
fi
