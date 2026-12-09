#!/bin/bash
# publish.sh — One-command build, sign, notarize, and publish Focus.dmg to GitHub Releases.
#
# After running this, anyone can download the newest Focus from one permanent link:
#   https://github.com/magnus-em/focus/releases/latest/download/Focus.dmg
# And every existing release Mac running Focus silently auto-updates when idle.
#
# Usage:
#   ./scripts/publish.sh                             # auto-bumps Stable patch version
#   ./scripts/publish.sh --beta                      # publishes a Beta pre-release (Beta channel testers only)
#   VERSION=2.1.0 ./scripts/publish.sh               # explicit Stable version
#   VERSION=2.2.0-beta.1 ./scripts/publish.sh --beta # explicit Beta version
set -euo pipefail
cd "$(dirname "$0")/.."

PRERELEASE=0
for arg in "$@"; do
    case "$arg" in
        --beta|--prerelease) PRERELEASE=1 ;;
    esac
done

if ! command -v gh >/dev/null 2>&1; then
    echo "error: GitHub CLI (gh) not found. Install with: brew install gh" >&2
    exit 1
fi

if [ -z "${VERSION:-}" ]; then
    LATEST_TAG="$(gh release list --limit 1 --json tagName --jq '.[0].tagName // empty' 2>/dev/null || true)"
    if [ "$PRERELEASE" = "1" ]; then
        if [[ "$LATEST_TAG" =~ ^v?([0-9]+)\.([0-9]+)\.([0-9]+)-beta\.([0-9]+)$ ]]; then
            VERSION="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.${BASH_REMATCH[3]}-beta.$((BASH_REMATCH[4] + 1))"
        elif [[ "$LATEST_TAG" =~ ^v?([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
            VERSION="${BASH_REMATCH[1]}.$((BASH_REMATCH[2] + 1)).0-beta.1"
        else
            VERSION="2.1.0-beta.1"
        fi
    else
        if [[ "$LATEST_TAG" =~ ^v?([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
            VERSION="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((BASH_REMATCH[3] + 1))"
        elif [[ "$LATEST_TAG" =~ ^v?([0-9]+)\.([0-9]+)\.([0-9]+)- ]]; then
            VERSION="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.${BASH_REMATCH[3]}"
        else
            VERSION="2.1.0"
        fi
    fi
fi

TAG="v$VERSION"
NOTES="${NOTES:-Focus $VERSION — standalone macOS focus workspace with Circle social Pods, automatic screen verification, and zero-click updates.}"

if [ -z "${NOTARY_PROFILE:-}" ] && [ -z "${SKIP_NOTARIZE:-}" ]; then
    NOTARY_PROFILE="focus-notary"
    echo "Using Keychain notarization profile: $NOTARY_PROFILE"
fi

FOCUS_STRIP_EMBEDDED_XAI_KEY=1 VERSION="$VERSION" NOTARY_PROFILE="${NOTARY_PROFILE:-}" ./scripts/release.sh

OUT_DIR="$PWD/.build/release-dist.noindex"
DMG="$OUT_DIR/Focus.dmg"
SUMS="$OUT_DIR/SHA256SUMS.txt"
EXT_ZIP="$OUT_DIR/Focus-Chrome-Extension.zip"
ASSETS=("$DMG" "$SUMS")
if [ -f "$EXT_ZIP" ]; then
    ASSETS+=("$EXT_ZIP")
fi

echo "── Publishing $TAG to GitHub Releases (prerelease=$PRERELEASE) ──"
if gh release view "$TAG" >/dev/null 2>&1; then
    gh release upload "$TAG" "${ASSETS[@]}" --clobber
else
    EXTRA_ARGS=()
    if [ "$PRERELEASE" = "1" ]; then
        EXTRA_ARGS+=(--prerelease)
    fi
    gh release create "$TAG" "${ASSETS[@]}" \
        --title "Focus $VERSION" \
        --notes "$NOTES" \
        ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"}
fi

echo ""
echo "── Live download link for your brother & friends ──"
if [ "$PRERELEASE" = "1" ]; then
    echo "Beta release: https://github.com/magnus-em/focus/releases/tag/$TAG"
else
    echo "https://github.com/magnus-em/focus/releases/latest/download/Focus.dmg"
fi
SOCIAL_URL="${FOCUS_SOCIAL_URL:-$(grep -v '^[[:space:]]*#' config/social-url.txt 2>/dev/null | tr -d '[:space:]' || true)}"
if [ -n "$SOCIAL_URL" ]; then
    echo "Invite landing page: $SOCIAL_URL/download"
fi
