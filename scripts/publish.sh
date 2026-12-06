#!/bin/bash
# publish.sh — One-command build, sign, notarize, and publish Focus.dmg to GitHub Releases.
#
# After running this, anyone can download the newest Focus from one permanent link:
#   https://github.com/magnus-em/focus/releases/latest/download/Focus.dmg
# And every existing release Mac running Focus silently auto-updates when idle.
#
# Usage:
#   ./scripts/publish.sh                             # auto-bumps patch version from latest GitHub tag
#   VERSION=2.0.0 ./scripts/publish.sh               # explicit version
#   NOTARY_PROFILE=focus-notary ./scripts/publish.sh # notarized release
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v gh >/dev/null 2>&1; then
    echo "error: GitHub CLI (gh) not found. Install with: brew install gh" >&2
    exit 1
fi

if [ -z "${VERSION:-}" ]; then
    LATEST_TAG="$(gh release list --limit 1 --json tagName --jq '.[0].tagName // empty' 2>/dev/null || true)"
    if [[ "$LATEST_TAG" =~ ^v?([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
        VERSION="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((BASH_REMATCH[3] + 1))"
    else
        VERSION="2.0.0"
    fi
fi

TAG="v$VERSION"
NOTES="${NOTES:-Focus $VERSION — standalone macOS focus workspace with Circle social Pods, automatic screen verification, and zero-click beta updates.}"

if [ -z "${NOTARY_PROFILE:-}" ] && [ -z "${SKIP_NOTARIZE:-}" ]; then
    if xcrun notarytool history --keychain-profile focus-notary >/dev/null 2>&1; then
        NOTARY_PROFILE="focus-notary"
        echo "Using Keychain notarization profile: $NOTARY_PROFILE"
    fi
fi

VERSION="$VERSION" NOTARY_PROFILE="${NOTARY_PROFILE:-}" ./scripts/release.sh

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
