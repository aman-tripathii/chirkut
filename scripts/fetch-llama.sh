#!/bin/bash
# Downloads llama.cpp's own macOS build (MIT), pinned by tag and sha256, and lays out llama-server
# with only the libraries it loads. Output: .build/llama/<tag>/engine. Does nothing once it exists.
#
# To update: take the tag from nightly-tag.txt in a stable release (v1.1.1 = b12977) and the
# sha256 from that tag's macos-arm64 asset.
set -euo pipefail
cd "$(dirname "$0")/.."
TAG=b12977
SHA256=3eca6041c3a4e1a42c56136c34b88c55f5dc52028b8947f3e688548de1d7b1c9
OUT=.build/llama/$TAG
ENGINE=$OUT/engine
if [ -f "$ENGINE/.complete" ]; then echo "$ENGINE"; exit 0; fi

mkdir -p "$OUT/unpacked" "$ENGINE"
ARCHIVE=$OUT/llama.tar.gz
curl -fsSL --retry 3 -o "$ARCHIVE" \
    "https://github.com/ggml-org/llama.cpp/releases/download/$TAG/llama-$TAG-bin-macos-arm64.tar.gz"
echo "$SHA256  $ARCHIVE" | shasum -a 256 -c - >/dev/null || { echo "error: llama.cpp checksum mismatch" >&2; exit 1; }
tar -xzf "$ARCHIVE" -C "$OUT/unpacked"
SERVER=$(find "$OUT/unpacked" -name llama-server -type f | head -1)
[ -n "$SERVER" ] || { echo "error: no llama-server in the archive" >&2; exit 1; }
FROM=$(dirname "$SERVER")

# llama-server, then every @rpath library it needs, followed until nothing new turns up.
cp "$SERVER" "$ENGINE/"
QUEUE=(llama-server)
while [ ${#QUEUE[@]} -gt 0 ]; do
    FILE=${QUEUE[0]}
    QUEUE=("${QUEUE[@]:1}")
    for LIB in $(otool -L "$ENGINE/$FILE" | awk '$1 ~ /^@rpath\// {sub("@rpath/", "", $1); print $1}'); do
        [ -e "$ENGINE/$LIB" ] && continue
        cp -L "$FROM/$LIB" "$ENGINE/$LIB"
        QUEUE+=("$LIB")
    done
    # Anything else outside macOS would be missing on another Mac.
    if otool -L "$ENGINE/$FILE" | tail -n +2 | awk '{print $1}' | grep -vE '^(@rpath/|/usr/lib/|/System/)'; then
        echo "error: $FILE needs a library that macOS does not have" >&2; exit 1
    fi
done
LICENCE=$(find "$OUT/unpacked" -name 'LICENSE*' -type f | head -1)
[ -n "$LICENCE" ] || { echo "error: no LICENSE in the archive" >&2; exit 1; }
cp "$LICENCE" "$ENGINE/LICENSE"
touch "$ENGINE/.complete"
echo "$ENGINE"
