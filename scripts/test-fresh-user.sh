#!/bin/bash
# test-fresh-user.sh — Launch Focus as a 100% clean brand-new user on your own Mac
# without touching your real sessions, UserDefaults, iCloud, or /Applications/Focus.app.
#
# Usage:
#   ./scripts/test-fresh-user.sh         # fresh wipe + opens onboarding
#   ./scripts/test-fresh-user.sh --keep  # relaunches the same sandbox to test persistence
set -euo pipefail
cd "$(dirname "$0")/.."

KEEP=0
for arg in "$@"; do
    case "$arg" in
        --keep) KEEP=1 ;;
    esac
done

SRC_APP=".build/app.noindex/Focus.app"
if [ ! -d "$SRC_APP" ]; then
    ./build.sh
fi

SANDBOX_ROOT="/tmp/focus-fresh-sandbox"
SANDBOX_HOME="$SANDBOX_ROOT/home"
SANDBOX_DATA="$SANDBOX_ROOT/FocusData"
SANDBOX_APP="$SANDBOX_ROOT/FocusSandbox.app"
SANDBOX_BUNDLE_ID="com.seismos.focus.sandbox"

if [ "$KEEP" = "0" ]; then
    rm -rf "$SANDBOX_ROOT"
    defaults delete "$SANDBOX_BUNDLE_ID" 2>/dev/null || true
fi

mkdir -p "$SANDBOX_HOME" "$SANDBOX_DATA"
rm -rf "$SANDBOX_APP"
cp -R "$SRC_APP" "$SANDBOX_APP"

# Isolate bundle ID and remove URL schemes so it never collides with your real Focus.app.
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $SANDBOX_BUNDLE_ID" "$SANDBOX_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$SANDBOX_APP/Contents/Info.plist" 2>/dev/null || true
codesign --force --deep --sign - "$SANDBOX_APP" >/dev/null 2>&1
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$SANDBOX_APP" 2>/dev/null || true

echo "Launching isolated fresh-user Focus sandbox (data=$SANDBOX_DATA, bundle=$SANDBOX_BUNDLE_ID)..."
echo "Your real Focus data and /Applications/Focus.app are completely untouched."
HOME="$SANDBOX_HOME" FOCUS_SANDBOX=1 FOCUS_SANDBOX_DIR="$SANDBOX_DATA" "$SANDBOX_APP/Contents/MacOS/Focus" &
echo "PID: $! (Quit FocusSandbox when done; re-run with --keep to test relaunch.)"
