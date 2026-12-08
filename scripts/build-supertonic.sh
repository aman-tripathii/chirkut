#!/bin/bash
# Builds the Supertonic voice helper (packaging/voices/supertonic/main.mm) against Microsoft's own
# ONNX Runtime build (MIT), pinned by version and sha256. Output: .build/supertonic/engine.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=1.32.0
SHA256=8ddca23f532b9d4fbb279ba9b08dab6c0ac94fdc9aec2eb44a1db7049216c043
OUT=.build/supertonic
ENGINE=$OUT/engine
FROM=$OUT/onnxruntime-osx-arm64-$VERSION
SOURCE=packaging/voices/supertonic/main.mm
mkdir -p "$ENGINE"
if [ ! -f "$FROM/LICENSE" ]; then
    curl -fsSL --retry 3 -o "$OUT/onnxruntime.tgz" "https://github.com/microsoft/onnxruntime/releases/download/v$VERSION/onnxruntime-osx-arm64-$VERSION.tgz"
    echo "$SHA256  $OUT/onnxruntime.tgz" | shasum -a 256 -c - >/dev/null || { echo "error: ONNX Runtime checksum mismatch" >&2; exit 1; }
    tar -xzf "$OUT/onnxruntime.tgz" -C "$OUT"
fi
if [ ! -x "$ENGINE/chirkut-voice" ] || [ "$SOURCE" -nt "$ENGINE/chirkut-voice" ]; then
    cp -L "$FROM/lib/libonnxruntime.$VERSION.dylib" "$ENGINE/libonnxruntime.1.dylib"
    strip -x "$ENGINE/libonnxruntime.1.dylib" 2>/dev/null
    codesign --force --sign - "$ENGINE/libonnxruntime.1.dylib" 2>/dev/null
    cat "$FROM/LICENSE" "$FROM/ThirdPartyNotices.txt" > "$ENGINE/LICENSE-onnxruntime.txt"
    clang++ -std=c++20 -O2 -fobjc-arc -mmacosx-version-min=26.0 -I "$FROM/include" "$SOURCE" "$ENGINE/libonnxruntime.1.dylib" -framework Foundation -Wl,-rpath,@executable_path -o "$ENGINE/chirkut-voice"
fi
echo "$ENGINE"
