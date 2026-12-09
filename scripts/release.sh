#!/bin/bash
# release.sh — Build, Developer-ID sign, notarize, staple, and package Focus.dmg for other Macs.
#
# Default mode signs with "Developer ID Application: Seismos Network LLC (MUR9TJXP6S)"
# using Focus-Release.entitlements (no device-UDID-locked provisioning profile), so any
# Mac can download and open Focus.dmg immediately with zero Gatekeeper warnings.
#
# Optional env vars:
#   VERSION="2.0.0"                        Marketing version (default: 2.0.0)
#   BUILD_NUMBER="200"                     CFBundleVersion (default: git rev-list count)
#   BUNDLE_ID="com.seismos.focus"          Neutral release bundle ID (default: com.seismos.focus)
#   NOTARY_PROFILE="focus-notary"          Keychain profile from `xcrun notarytool store-credentials`
#   SKIP_NOTARIZE=1                        Skip notarization (for local dry-run verification)
#   DEV_ID_PROFILE="/path/to.provisionprofile" Optional Developer ID profile for CloudKit Production
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-2.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
BUNDLE_ID="${BUNDLE_ID:-com.seismos.focus}"
SOCIAL_URL="${FOCUS_SOCIAL_URL:-$(grep -v '^[[:space:]]*#' config/social-url.txt 2>/dev/null | tr -d '[:space:]' || true)}"
BUNDLED_XAI_KEY=""
if [ "${FOCUS_STRIP_EMBEDDED_XAI_KEY:-0}" != "1" ] && [ -s "config/xai-key.txt" ]; then
    BUNDLED_XAI_KEY="$(grep -v '^[[:space:]]*#' config/xai-key.txt 2>/dev/null | tr -d '[:space:]' | base64 | tr -d '\n' || true)"
fi
DOWNLOAD_URL="${FOCUS_DOWNLOAD_URL:-https://github.com/magnus-em/focus/releases/latest/download/Focus.dmg}"
SIGN_IDENTITY="${FOCUS_RELEASE_IDENTITY:-$(security find-identity -v -p codesigning | grep 'Developer ID Application' | head -1 | sed -E 's/.*"(.*)"/\1/')}"

if [ -z "$SIGN_IDENTITY" ]; then
    echo "error: no 'Developer ID Application' certificate found in Keychain." >&2
    exit 1
fi

if [ -d /Applications/Xcode.app ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

echo "── Building public release binary (Focus $VERSION build $BUILD_NUMBER · $BUNDLE_ID · no FOCUS_LOCAL) ──"
# Isolated scratch path prevents local -DFOCUS_LOCAL objects from bleeding into or invalidating public releases.
PUBLIC_SCRATCH="$PWD/.build/public-release"
swift build -c release --scratch-path "$PUBLIC_SCRATCH"

OUT_DIR="$PWD/.build/release-dist.noindex"
APP="$OUT_DIR/Focus.app"
DMG="$OUT_DIR/Focus-$VERSION.dmg"
rm -rf "$OUT_DIR"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$PUBLIC_SCRATCH/release/Focus" "$APP/Contents/MacOS/Focus"
if [ -d "$PUBLIC_SCRATCH/release/Focus_Focus.bundle" ]; then
    cp -R "$PUBLIC_SCRATCH/release/Focus_Focus.bundle" "$APP/Contents/Resources/"
fi
if [ -d "ChromeExtension" ]; then
    cp -R ChromeExtension "$APP/Contents/Resources/ChromeExtension"
    rm -rf "$APP/Contents/Resources/ChromeExtension/tests"
fi

swift make_icon.swift > /dev/null
iconutil -c icns /tmp/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Focus</string>
    <key>CFBundleDisplayName</key>
    <string>Focus</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleExecutable</key>
    <string>Focus</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>FocusSocialServerURL</key>
    <string>$SOCIAL_URL</string>
    <key>FocusBundledXAIKey</key>
    <string>$BUNDLED_XAI_KEY</string>
    <key>FocusDownloadURL</key>
    <string>$DOWNLOAD_URL</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>$BUNDLE_ID</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>focus</string>
                <string>focustracker</string>
            </array>
        </dict>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Optional dictation for daily reflections.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Detects scheduled classes and meetings so Focus tracks them cleanly without interrupting you.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Turns spoken daily reflections into text on-device.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Optional fast local sync across your own Apple devices on the same Wi-Fi.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_focus-timer._tcp</string>
        <string>_focus-timer._udp</string>
    </array>
</dict>
</plist>
EOF

ENTITLEMENTS="$PWD/Focus-Release.entitlements"
if [ -n "${DEV_ID_PROFILE:-}" ] && [ -f "$DEV_ID_PROFILE" ]; then
    cp "$DEV_ID_PROFILE" "$APP/Contents/embedded.provisionprofile"
    echo "Embedded Developer ID provisioning profile: $DEV_ID_PROFILE"
fi

# Strip extended attributes before signing.
STAGED="/tmp/FocusRelease.app"
rm -rf "$STAGED"
ditto --norsrc --noextattr --noacl "$APP" "$STAGED"
rm -rf "$APP"
mv "$STAGED" "$APP"

codesign_retry() {
    local attempt
    for attempt in 1 2 3; do
        if codesign "$@"; then
            return 0
        fi
        echo "codesign attempt $attempt failed (retrying)..." >&2
        sleep 2
    done
    return 1
}

echo "── Signing with Developer ID: $SIGN_IDENTITY ──"
codesign_retry --force --deep --timestamp --options runtime \
    --entitlements "$ENTITLEMENTS" \
    --sign "$SIGN_IDENTITY" \
    "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"

echo "── Packaging DMG ──"
DMG_ROOT="$OUT_DIR/dmg-root"
mkdir -p "$DMG_ROOT"
cp -R "$APP" "$DMG_ROOT/Focus.app"
ln -s /Applications "$DMG_ROOT/Applications"
hdiutil create -volname "Focus $VERSION" -srcfolder "$DMG_ROOT" -ov -format UDZO "$DMG" > /dev/null
rm -rf "$DMG_ROOT"

codesign_retry --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" 2>/dev/null || true
rm -rf "$APP"

if [ -z "${SKIP_NOTARIZE:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
    echo "── Submitting to Apple Notary Service (profile: $NOTARY_PROFILE) ──"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature -v "$DMG"
else
    echo "Skipping notarization (set NOTARY_PROFILE=<keychain-profile> to notarize & staple)."
fi

SHA256=$(shasum -a 256 "$DMG" | awk '{print $1}')
CANONICAL_DMG="$OUT_DIR/Focus.dmg"
cp "$DMG" "$CANONICAL_DMG"
if [ -d "ChromeExtension" ]; then
    EXT_STAGE="$OUT_DIR/ext-stage"
    rm -rf "$EXT_STAGE"
    mkdir -p "$EXT_STAGE"
    cp -R ChromeExtension "$EXT_STAGE/Focus-Chrome-Extension"
    rm -rf "$EXT_STAGE/Focus-Chrome-Extension/tests"
    (cd "$EXT_STAGE" && zip -qry "$OUT_DIR/Focus-Chrome-Extension.zip" Focus-Chrome-Extension)
    rm -rf "$EXT_STAGE"
fi
echo "$SHA256  $(basename "$DMG")" > "$OUT_DIR/SHA256SUMS.txt"
echo "$SHA256  Focus.dmg" >> "$OUT_DIR/SHA256SUMS.txt"

echo "── Release ready ──"
echo "DMG:    $CANONICAL_DMG"
echo "Chrome: $OUT_DIR/Focus-Chrome-Extension.zip"
echo "SHA256: $SHA256"
