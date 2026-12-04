#!/bin/bash
# Builds ThirdParty/mediaremote-adapter's MediaRemoteAdapter.framework with clang (no cmake),
# the same sources and flags as its CMakeLists.txt. Output: .build/mediaremote/MediaRemoteAdapter.framework
set -euo pipefail
cd "$(dirname "$0")/.."
SRC=ThirdParty/mediaremote-adapter
OUT=.build/mediaremote
FW="$OUT/MediaRemoteAdapter.framework"
rm -rf "$FW"
mkdir -p "$FW/Versions/A/Resources" "$FW/Versions/A/Headers"
SOURCES=(env get globals keys now_playing repeat seek send shuffle speed stream commands test)
FILES=()
for s in "${SOURCES[@]}"; do FILES+=("$SRC/src/adapter/$s.m"); done
FILES+=("$SRC/src/private/MediaRemote.m" "$SRC/src/utility/Debounce.m" "$SRC/src/utility/helpers.m")
clang -dynamiclib -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -fvisibility=default -O2 \
    -I"$SRC/include" -I"$SRC/src" \
    -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
    -install_name @rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter \
    -o "$FW/Versions/A/MediaRemoteAdapter" "${FILES[@]}"
cp "$SRC/include/MediaRemoteAdapter.h" "$FW/Versions/A/Headers/"
cat > "$FW/Versions/A/Resources/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>MediaRemoteAdapter</string>
<key>CFBundleIdentifier</key><string>com.vandenbe.MediaRemoteAdapter</string>
<key>CFBundleName</key><string>MediaRemoteAdapter</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>0.1.0</string>
</dict></plist>
PLIST
ln -s A "$FW/Versions/Current"
ln -s Versions/Current/MediaRemoteAdapter "$FW/MediaRemoteAdapter"
ln -s Versions/Current/Resources "$FW/Resources"
ln -s Versions/Current/Headers "$FW/Headers"
echo "$FW"
