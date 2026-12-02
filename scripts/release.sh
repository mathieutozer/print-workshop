#!/bin/sh
# release.sh - Build Spools.app for Release, sign it with a Developer ID,
# notarize and staple it, and zip it as build/Spools.zip, ready to download.
#
#     TEAM_ID=XXXXXXXXXX NOTARY_PROFILE=name scripts/release.sh
#
# NOTARY_PROFILE is a notarytool keychain profile (xcrun notarytool
# store-credentials). In CI, NOTARY_KEY/NOTARY_KEY_ID/NOTARY_ISSUER (an App
# Store Connect API key) are used instead when set.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/build"
: "${TEAM_ID:?set TEAM_ID to your Apple Developer team id}"
rm -rf "$OUT" && mkdir -p "$OUT"

xcodebuild build -project "$ROOT/Spools/Spools.xcodeproj" -scheme Spools \
    -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath "$OUT/dd" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
    DEVELOPMENT_TEAM="$TEAM_ID" ENABLE_HARDENED_RUNTIME=YES CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    OTHER_CODE_SIGN_FLAGS=--timestamp -quiet

APP="$OUT/dd/Build/Products/Release/Spools.app"
codesign --verify --deep --strict "$APP"
ditto -c -k --keepParent "$APP" "$OUT/Spools.zip"

if [ -n "$NOTARY_KEY" ]; then
    printf '%s' "$NOTARY_KEY" > "$OUT/key.p8"
    xcrun notarytool submit "$OUT/Spools.zip" --wait \
        --key "$OUT/key.p8" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER"
    rm -f "$OUT/key.p8"
else
    xcrun notarytool submit "$OUT/Spools.zip" --wait --keychain-profile "${NOTARY_PROFILE:?set NOTARY_PROFILE}"
fi
xcrun stapler staple "$APP"
rm "$OUT/Spools.zip" && ditto -c -k --keepParent "$APP" "$OUT/Spools.zip"
spctl --assess --type execute -v "$APP"
echo "Ready: $OUT/Spools.zip"
