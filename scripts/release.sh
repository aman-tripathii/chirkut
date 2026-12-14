#!/bin/sh
# Builds a release DMG and (re)generates the signed Sparkle appcast.
#
#   CHIRKUT_APPCAST_URL=https://host/appcast.xml \
#   CHIRKUT_SPARKLE_ED_KEY=<public key from generate_keys> \
#   CHIRKUT_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
#   CHIRKUT_NOTARY_PROFILE=<notarytool profile> \
#   scripts/release.sh
#
# What it does:
#   1. Runs scripts/package.sh with the feed URL and public key, so the built app's Info.plist
#      carries real values and Sparkle wakes up (see Sources/Chirkut/Updater.swift).
#   2. Copies the new DMG into the releases directory (default ~/Documents/chirkut-releases),
#      which is the archive the appcast indexes. Older DMGs there stay, so Sparkle can offer the
#      right update to whichever version a tester runs.
#   3. Runs Sparkle's generate_appcast over that directory. It signs every DMG with the private
#      EdDSA key from your login Keychain and writes appcast.xml next to them.
#
# Then upload every DMG in the releases directory AND appcast.xml to the host that serves
# CHIRKUT_APPCAST_URL. The signing key must already exist (scripts, generate_keys). This never
# touches the key except through generate_appcast, which reads it from the Keychain.
set -eu
cd "$(dirname "$0")/.."

: "${CHIRKUT_APPCAST_URL:?set CHIRKUT_APPCAST_URL to the https URL the appcast will be served from}"
: "${CHIRKUT_SPARKLE_ED_KEY:?set CHIRKUT_SPARKLE_ED_KEY to the public key printed by generate_keys}"
: "${CHIRKUT_SIGN_IDENTITY:?set CHIRKUT_SIGN_IDENTITY to a Developer ID: Sparkle refuses an update whose signature does not match the running app}"

case "$CHIRKUT_APPCAST_URL" in
    https://*) ;;
    *) echo "error: CHIRKUT_APPCAST_URL must be https" >&2; exit 1 ;;
esac

VERSION=$(cat VERSION)
# The appcast directory holds ONLY updater-era DMGs, all built with this same feed URL. It is not
# the historical ~/Documents/chirkut-releases folder: mixing in pre-updater DMGs (no feed URL, or a
# different one) makes generate_appcast fail with "multiple appcasts found". Each release drops its
# DMG here and the whole set is re-indexed, so Sparkle can still offer the right update to an older
# version a tester runs.
APPCAST_DIR=${CHIRKUT_APPCAST_DIR:-$HOME/Documents/chirkut-releases/appcast}
# Where the DMGs are downloaded from. Defaults to the appcast's own directory, i.e. the DMGs sit
# beside appcast.xml on the host. Override if downloads live on a different path or CDN.
DOWNLOAD_PREFIX=${CHIRKUT_DOWNLOAD_PREFIX:-$(dirname "$CHIRKUT_APPCAST_URL")/}

echo "==> Building and signing the release DMG (version $VERSION)"
scripts/package.sh

mkdir -p "$APPCAST_DIR"
cp "dist/Chirkut-$VERSION.dmg" "$APPCAST_DIR/"

GENERATE_APPCAST=$(find .build/artifacts -name generate_appcast -path "*Sparkle*" | head -1)
[ -n "$GENERATE_APPCAST" ] || { echo "error: generate_appcast not found (run: swift package resolve)" >&2; exit 1; }

echo "==> Signing archives and writing the appcast"
"$GENERATE_APPCAST" \
    --download-url-prefix "$DOWNLOAD_PREFIX" \
    -o "$APPCAST_DIR/appcast.xml" \
    "$APPCAST_DIR"

echo "==> Done"
echo "    Upload to the host serving $CHIRKUT_APPCAST_URL:"
echo "      - $APPCAST_DIR/appcast.xml"
echo "      - every Chirkut-*.dmg in $APPCAST_DIR"
echo "    Verify the live feed: curl -s $CHIRKUT_APPCAST_URL | head"
