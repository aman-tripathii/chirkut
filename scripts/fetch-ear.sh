#!/bin/bash
# Downloads the second ear's two runtimes, pinned by version and sha256 (SecondEar.swift):
#   transcribe.cpp (MIT) for the second recogniser, sherpa-onnx (Apache-2.0) with ONNX Runtime
#   (MIT) for the voice print. Output: .build/ear/<versions>/{transcribe,sherpa}. Does nothing once
#   it exists. The models are not here, and the app does not download them yet: they are placed
#   in Application Support/Chirkut/Ear by hand, so the shared DMG leaves these libraries out.
set -euo pipefail
cd "$(dirname "$0")/.."
TRANSCRIBE=0.6.0
TRANSCRIBE_SHA256=fd0449374270bf29e38669dbb503d9ab646b0ee6f04a6fff208f2e76c41bde2a
SHERPA=2.0.3
SHERPA_SHA256=fb8854a17d2abd0704217da577a555a6b4b949f509f54f6e5386ded7c74b8818
OUT=.build/ear/t$TRANSCRIBE-s$SHERPA
EAR=$OUT/ear
if [ -f "$EAR/.complete" ]; then echo "$EAR"; exit 0; fi
mkdir -p "$OUT/unpacked" "$EAR/transcribe" "$EAR/sherpa"

curl -fsSL --retry 3 -o "$OUT/transcribe.tar.gz" \
    "https://github.com/handy-computer/transcribe.cpp/releases/download/v$TRANSCRIBE/transcribe-native-$TRANSCRIBE-macos-arm64-metal.tar.gz"
echo "$TRANSCRIBE_SHA256  $OUT/transcribe.tar.gz" | shasum -a 256 -c - >/dev/null || { echo "error: transcribe.cpp checksum mismatch" >&2; exit 1; }
tar -xzf "$OUT/transcribe.tar.gz" -C "$OUT/unpacked"
cp "$OUT"/unpacked/transcribe-native-macos-arm64-metal/*.dylib "$EAR/transcribe/"
cp -R "$OUT/unpacked/transcribe-native-macos-arm64-metal/licenses" "$EAR/transcribe/licenses"

curl -fsSL --retry 3 -o "$OUT/sherpa.tar.bz2" \
    "https://github.com/k2-fsa/sherpa-onnx/releases/download/v$SHERPA/sherpa-onnx-v$SHERPA-osx-arm64-shared-no-tts-lib.tar.bz2"
echo "$SHERPA_SHA256  $OUT/sherpa.tar.bz2" | shasum -a 256 -c - >/dev/null || { echo "error: sherpa-onnx checksum mismatch" >&2; exit 1; }
tar -xjf "$OUT/sherpa.tar.bz2" -C "$OUT/unpacked"
cp "$OUT/unpacked/sherpa-onnx-v$SHERPA-osx-arm64-shared-no-tts-lib/lib/libsherpa-onnx-c-api.dylib" \
   "$OUT/unpacked/sherpa-onnx-v$SHERPA-osx-arm64-shared-no-tts-lib/lib/libonnxruntime.dylib" "$EAR/sherpa/"

for LIB in "$EAR"/*/*.dylib; do
    if otool -L "$LIB" | tail -n +2 | awk '{print $1}' | grep -vE '^(@rpath/|@loader_path/|/usr/lib/|/System/)'; then
        echo "error: $LIB needs a library that macOS does not have" >&2; exit 1
    fi
done
touch "$EAR/.complete"
echo "$EAR"
