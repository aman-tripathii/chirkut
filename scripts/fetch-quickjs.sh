#!/bin/bash
# Downloads QuickJS-ng's WASI build (MIT), pinned by tag and sha256, for the run_javascript tool: Gemma's
# JavaScript runs inside it on WasmKit, with no file system and no network. Output: the .wasm path.
# Does nothing once it exists.
#
# To update: a new tag from https://github.com/quickjs-ng/quickjs/releases and the sha256 of its qjs-wasi.wasm.
set -euo pipefail
cd "$(dirname "$0")/.."
TAG=v0.18.0
SHA256=2c218412cb8b17e46ee91bea7556ec38f5b9b6bd6312fddd3ceeed14aa71eaaa
OUT=.build/quickjs/$TAG
FILE=$OUT/qjs-wasi.wasm
if [ -f "$FILE" ] && echo "$SHA256  $FILE" | shasum -a 256 -c - >/dev/null 2>&1; then echo "$FILE"; exit 0; fi
mkdir -p "$OUT"
curl -fsSL --retry 3 -o "$FILE.part" "https://github.com/quickjs-ng/quickjs/releases/download/$TAG/qjs-wasi.wasm"
echo "$SHA256  $FILE.part" | shasum -a 256 -c - >/dev/null || { rm -f "$FILE.part"; echo "error: QuickJS-ng checksum mismatch" >&2; exit 1; }
mv "$FILE.part" "$FILE"
curl -fsSL --retry 3 -o "$OUT/LICENSE" "https://raw.githubusercontent.com/quickjs-ng/quickjs/$TAG/LICENSE"
echo "$FILE"
