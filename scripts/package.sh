#!/bin/sh
# Builds dist/Chirkut.app and dist/Chirkut-<version>.dmg.
#
#   scripts/package.sh
#
# Environment:
#   CHIRKUT_SIGN_IDENTITY   codesign identity, e.g. "Developer ID Application: Name (TEAMID)", or dev
#                           or local. Default: Apple Development, else the local certificate, else
#                           ad-hoc (see below).
#   CHIRKUT_NOTARY_PROFILE  notarytool keychain profile (xcrun notarytool store-credentials).
#                           When set, the DMG is notarized and stapled. Needs a Developer ID.
#   CHIRKUT_BUNDLE_ID       default app.chirkut.Chirkut. Permissions and settings are tied to it:
#                           settle it before the first public release.
set -eu
cd "$(dirname "$0")/.."

VERSION=$(cat VERSION)
# By time, so every build is newer than the last. (The commit count went down after squash merges,
# and RunnableCopy reuses a helper copy with the same build number.)
BUILD=$(date -u +%Y%m%d.%H%M)
BUNDLE_ID=${CHIRKUT_BUNDLE_ID:-app.chirkut.Chirkut}
# Which certificate signs, when CHIRKUT_SIGN_IDENTITY names none:
#   1. the first valid "Apple Development" identity (a free Personal Team in Xcode is enough);
#   2. else the self-signed "Chirkut Local Signing" certificate;
#   3. else ad-hoc ("-"), which loses permissions on every rebuild.
# Apple Development comes first because it carries a team ID. macOS ties Keychain items to the
# signing team when there is one, and to each build's hash when there is none: with the local
# certificate every rebuild asked for the login password before reading the saved API keys (six
# build hashes had piled up on one item, 2026-12-17). Permissions (Accessibility, Microphone,
# Screen Recording) follow the designated requirement, which a team keeps across certificate renewals.
# CHIRKUT_SIGN_IDENTITY=dev forces Apple Development (an error if there is none); =local forces the
# local certificate.
LOCAL_IDENTITY="Chirkut Local Signing"
DEV_IDENTITY=$(security find-identity -v -p codesigning | awk '/"Apple Development/ {print $2; exit}')
case "${CHIRKUT_SIGN_IDENTITY:-}" in
dev)
    if [ -z "$DEV_IDENTITY" ]; then
        echo "error: no valid Apple Development identity (Xcode, Settings, Accounts, Manage Certificates)" >&2
        exit 1
    fi
    CHIRKUT_SIGN_IDENTITY=$DEV_IDENTITY ;;
local) CHIRKUT_SIGN_IDENTITY=$LOCAL_IDENTITY ;;
"")
    if [ -n "$DEV_IDENTITY" ]; then CHIRKUT_SIGN_IDENTITY=$DEV_IDENTITY
    elif security find-certificate -c "$LOCAL_IDENTITY" >/dev/null 2>&1; then CHIRKUT_SIGN_IDENTITY=$LOCAL_IDENTITY
    fi ;;
esac
IDENTITY=${CHIRKUT_SIGN_IDENTITY:--}
NOTARY_PROFILE=${CHIRKUT_NOTARY_PROFILE:-}

if [ -n "$NOTARY_PROFILE" ] && [ "$IDENTITY" = "-" ]; then
    echo "error: notarization needs a Developer ID (set CHIRKUT_SIGN_IDENTITY)" >&2
    exit 1
fi

DIST=dist
APP="$DIST/Chirkut.app"
DMG="$DIST/Chirkut-$VERSION.dmg"

echo "==> Signing with: $IDENTITY"
echo "==> Building release (arm64)"
swift build -c release --arch arm64 >/dev/null
BIN=$(swift build -c release --arch arm64 --show-bin-path)

echo "==> Assembling $APP"
rm -rf "$DIST"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Chirkut" "$BIN/chirkut-hook" "$BIN/chirkut-cli" "$BIN/chirkut-browser-host" "$APP/Contents/MacOS/"
# The Sparkle feed and public key default to their placeholders when unset, which keeps the updater
# dormant (Updater.swift). Set both only for a real release. | is the delimiter: the URL and the
# base64 key hold slashes but never a pipe.
sed -e "s/__BUNDLE_ID__/$BUNDLE_ID/" -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" \
    -e "s|__APPCAST_URL__|${CHIRKUT_APPCAST_URL:-__APPCAST_URL__}|" \
    -e "s|__SPARKLE_ED_KEY__|${CHIRKUT_SPARKLE_ED_KEY:-__SPARKLE_ED_KEY__}|" \
    packaging/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> MediaRemote adapter (ThirdParty/mediaremote-adapter, BSD-3-Clause)"
scripts/build-mediaremote.sh >/dev/null
mkdir -p "$APP/Contents/Resources/MediaRemote"
cp -R .build/mediaremote/MediaRemoteAdapter.framework "$APP/Contents/Resources/MediaRemote/"
cp ThirdParty/mediaremote-adapter/bin/mediaremote-adapter.pl ThirdParty/mediaremote-adapter/LICENSE \
    "$APP/Contents/Resources/MediaRemote/"

echo "==> Model engine (llama.cpp, MIT)"
ENGINE=$(scripts/fetch-llama.sh)
mkdir -p "$APP/Contents/Resources/llama"
cp "$ENGINE"/* "$APP/Contents/Resources/llama/"

echo "==> JavaScript sandbox (QuickJS-ng MIT, run on WasmKit MIT)"
QJS=$(scripts/fetch-quickjs.sh)
mkdir -p "$APP/Contents/Resources/quickjs"
cp "$QJS" "$(dirname "$QJS")/LICENSE" "$APP/Contents/Resources/quickjs/"

echo "==> Second ear (transcribe.cpp MIT, sherpa-onnx Apache-2.0, ONNX Runtime MIT)"
EAR=$(scripts/fetch-ear.sh)
mkdir -p "$APP/Contents/Frameworks/Ear"
mkdir -p "$APP/Contents/Frameworks/Ear/transcribe" "$APP/Contents/Frameworks/Ear/sherpa" "$APP/Contents/Resources/EarLicences"
cp "$EAR"/transcribe/*.dylib "$APP/Contents/Frameworks/Ear/transcribe/"
cp "$EAR"/sherpa/*.dylib "$APP/Contents/Frameworks/Ear/sherpa/"
# Frameworks holds code only, or the bundle cannot be signed.
cp -R "$EAR/transcribe/licenses" "$APP/Contents/Resources/EarLicences/transcribe"

# The helper for the optional Mithi voices; the voices and their Python are a download (VoicePack.swift).
mkdir -p "$APP/Contents/Resources/voices"
cp -R packaging/voices/mithi "$APP/Contents/Resources/voices/"
mkdir -p "$APP/Contents/Resources/voices/supertonic"
cp "$(scripts/build-supertonic.sh)"/* "$APP/Contents/Resources/voices/supertonic/"
mkdir -p "$APP/Contents/Resources/Character"
cp design/character/*.jpg "$APP/Contents/Resources/Character/"
mkdir -p "$APP/Contents/Resources/Character/parts"
cp design/character/puppet/parts/*.png "$APP/Contents/Resources/Character/parts/"
# Settings window: Kalam for the name (OFL) and CC0 product logos (design/logos/icons-credits.json).
mkdir -p "$APP/Contents/Resources/Fonts" "$APP/Contents/Resources/Logos" "$APP/Contents/Resources/Icons"
cp design/fonts/*.ttf design/fonts/OFL.txt "$APP/Contents/Resources/Fonts/"
cp design/logos/*.svg "$APP/Contents/Resources/Logos/"
cp design/icons/*.svg "$APP/Contents/Resources/Icons/"

echo "==> Auto-updater (Sparkle, MIT)"
SPARKLE_FW=$(find .build/artifacts -path "*Sparkle.xcframework/macos-arm64*/Sparkle.framework" | head -1)
[ -n "$SPARKLE_FW" ] || { echo "error: Sparkle.framework not found (swift build did not resolve it)" >&2; exit 1; }
mkdir -p "$APP/Contents/Frameworks"
cp -R "$SPARKLE_FW" "$APP/Contents/Frameworks/"

echo "==> Icon"
swift scripts/make-icon.swift "$DIST/AppIcon.iconset"
iconutil -c icns "$DIST/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$DIST/AppIcon.iconset"

echo "==> Signing ($([ "$IDENTITY" = "-" ] && echo ad-hoc || echo "$IDENTITY"))"
TIMESTAMP="--timestamp"
[ "$IDENTITY" = "-" ] || [ "$IDENTITY" = "$LOCAL_IDENTITY" ] && TIMESTAMP=""
# Inside out: helpers first, then the bundle (which seals them).
codesign --force $TIMESTAMP --sign "$IDENTITY" "$APP/Contents/Resources/MediaRemote/MediaRemoteAdapter.framework"
# The hardened runtime only loads libraries from the same Apple team, and ad-hoc and self-signed
# builds have no team, so there the engine goes without it.
ENGINE_RUNTIME="--options runtime"
[ "$IDENTITY" = "-" ] || [ "$IDENTITY" = "$LOCAL_IDENTITY" ] && ENGINE_RUNTIME=""
for library in "$APP"/Contents/Resources/llama/*.dylib; do
    codesign --force $TIMESTAMP --sign "$IDENTITY" "$library"
done
codesign --force $ENGINE_RUNTIME $TIMESTAMP --sign "$IDENTITY" "$APP/Contents/Resources/llama/llama-server"
codesign --force $TIMESTAMP --sign "$IDENTITY" "$APP/Contents/Resources/voices/supertonic/libonnxruntime.1.dylib"
codesign --force $ENGINE_RUNTIME $TIMESTAMP --sign "$IDENTITY" "$APP/Contents/Resources/voices/supertonic/chirkut-voice"
# Loaded into the app itself: signed by the same identity, or the hardened runtime refuses them.
for library in "$APP"/Contents/Frameworks/Ear/*/*.dylib; do
    codesign --force $TIMESTAMP --sign "$IDENTITY" "$library"
done
for helper in chirkut-hook chirkut-cli chirkut-browser-host; do
    codesign --force --options runtime $TIMESTAMP --sign "$IDENTITY" "$APP/Contents/MacOS/$helper"
done
# Sparkle, signed inside out so the app's seal covers it. A non-sandboxed app does not use the XPC
# services, but they are signed anyway so the bundle validates. Hardened runtime where there is a
# team (Developer ID); ad-hoc and self-signed builds have none, as with the engine above.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
SPARKLE_RUNTIME="--options runtime"
[ "$IDENTITY" = "-" ] || [ "$IDENTITY" = "$LOCAL_IDENTITY" ] && SPARKLE_RUNTIME=""
codesign --force $SPARKLE_RUNTIME $TIMESTAMP --sign "$IDENTITY" "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
codesign --force $SPARKLE_RUNTIME $TIMESTAMP --sign "$IDENTITY" "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
codesign --force $SPARKLE_RUNTIME $TIMESTAMP --sign "$IDENTITY" "$SPARKLE/Versions/B/Autoupdate"
codesign --force $SPARKLE_RUNTIME $TIMESTAMP --sign "$IDENTITY" "$SPARKLE/Versions/B/Updater.app"
codesign --force $SPARKLE_RUNTIME $TIMESTAMP --sign "$IDENTITY" "$SPARKLE"

# The second ear's libraries load into the app. With a Developer ID they share its team and load as
# they are; ad-hoc and self-signed builds have no team, so only those may load libraries they signed.
ENTITLEMENTS=packaging/Chirkut.entitlements
if [ "$IDENTITY" = "-" ] || [ "$IDENTITY" = "$LOCAL_IDENTITY" ]; then
    ENTITLEMENTS="$DIST/Chirkut-local.entitlements"
    cp packaging/Chirkut.entitlements "$ENTITLEMENTS"
    /usr/libexec/PlistBuddy -c "Add :com.apple.security.cs.disable-library-validation bool true" "$ENTITLEMENTS"
fi
codesign --force --options runtime $TIMESTAMP --entitlements "$ENTITLEMENTS" \
    --sign "$IDENTITY" "$APP"
codesign --verify --strict --deep "$APP"

echo "==> Disk image"
STAGE="$DIST/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
# The shared copy leaves out the second ear: its models are not downloadable yet, so on a
# friend's Mac its 41 MB of libraries would do nothing. dist/Chirkut.app keeps it. Removing files
# breaks the bundle's seal, so the copy is sealed again (its helpers keep their own signatures).
rm -rf "$STAGE/Chirkut.app/Contents/Frameworks/Ear" "$STAGE/Chirkut.app/Contents/Resources/EarLicences"
rmdir "$STAGE/Chirkut.app/Contents/Frameworks" 2>/dev/null || true
codesign --force --options runtime $TIMESTAMP --entitlements "$ENTITLEMENTS" \
    --sign "$IDENTITY" "$STAGE/Chirkut.app"
codesign --verify --strict --deep "$STAGE/Chirkut.app"
ln -s /Applications "$STAGE/Applications"
cp "packaging/Read Me First.txt" "$STAGE/"
hdiutil create -quiet -volname "Chirkut" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"
hdiutil verify -quiet "$DMG"
[ "$IDENTITY" != "-" ] && codesign --force $TIMESTAMP --sign "$IDENTITY" "$DMG"

if [ -n "$NOTARY_PROFILE" ]; then
    echo "==> Notarizing (this waits for Apple)"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
fi

echo "==> Done"
echo "    $APP  ($VERSION build $BUILD, $BUNDLE_ID)"
echo "    $DMG  ($(du -h "$DMG" | cut -f1))"
