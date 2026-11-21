#!/bin/bash
# Builds llama.cpp (MIT) with Metal as one static library, Vendor/llama/lib/libllamacpp.a, with its headers in
# Vendor/llama/include (all out of git), for meaning search in History (EmbeddingGemma 2's text model). Apple silicon
# only: on an Intel Mac the feature isn't there. Pinned to one commit, with one patch that stops an embedding context
# from reserving logits. Does nothing when that build is already there, so the Xcode build runs it every time.
set -euo pipefail
cd "$(dirname "$0")/.."
# Xcode's script phases don't see Homebrew's tools otherwise.
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
TAG=b11461
COMMIT=4d756bc72bf00a4aacf410ae15a2d315f3db400d   # TAG's commit: a tag can be moved, a commit can't
PATCHES=(scripts/llama.cpp-no-logits.patch)
SOURCE=Vendor/llama.cpp
BUILD=Vendor/llama-build
OUT=Vendor/llama
STAMP="$TAG $(cat "${PATCHES[@]}" | shasum -a 256 | cut -c1-12) metal arm64"
if [[ -f "$OUT/lib/libllamacpp.a" && "$(cat "$OUT/BUILD" 2>/dev/null)" == "$STAMP" ]]; then
  exit 0
fi
command -v cmake > /dev/null || { echo "error: building llama.cpp needs CMake (brew install cmake)" >&2; exit 1; }
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
# Xcode's own build settings would steer CMake's compiler checks.
unset SDKROOT ARCHS MACOSX_DEPLOYMENT_TARGET CC CXX LD CFLAGS CXXFLAGS LDFLAGS

if [[ ! -d "$SOURCE" ]]; then
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$TAG" https://github.com/ggml-org/llama.cpp "$SOURCE"
fi
if [[ "$(git -C "$SOURCE" rev-parse HEAD)" != "$COMMIT" ]]; then
  echo "error: llama.cpp's $TAG isn't commit $COMMIT here: not building it" >&2
  exit 1
fi
# Without it, every input token costs 1 MiB of logits an embedding model never produces (262k vocabulary).
for PATCH in "${PATCHES[@]}"; do
  if git -C "$SOURCE" apply --check "../../$PATCH" 2>/dev/null; then
    git -C "$SOURCE" apply "../../$PATCH"
  fi
done

GENERATOR=$(command -v ninja > /dev/null && echo Ninja || echo "Unix Makefiles")
cmake -S "$SOURCE" -B "$BUILD" -G "$GENERATOR" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
  -DGGML_NATIVE=OFF -DLLAMA_BUILD_COMMON=OFF -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_BUILD_SERVER=OFF \
  -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_APP=OFF -DLLAMA_BUILD_UI=OFF -DLLAMA_OPENSSL=OFF > /dev/null
cmake --build "$BUILD" --config Release -j "$(sysctl -n hw.ncpu)" --target llama > /dev/null

mkdir -p "$OUT/lib" "$OUT/include"
B="$BUILD"
LIBS=($B/src/libllama.a $B/ggml/src/libggml.a $B/ggml/src/libggml-base.a $B/ggml/src/libggml-cpu.a
      $B/ggml/src/ggml-metal/libggml-metal.a $B/ggml/src/ggml-blas/libggml-blas.a)
[[ -f $B/vendor/hash/libvendor-hash.a ]] && LIBS+=($B/vendor/hash/libvendor-hash.a)
xcrun libtool -static -no_warning_for_no_symbols -o "$OUT/lib/libllamacpp.a" "${LIBS[@]}"
cp "$SOURCE/include/llama.h" "$SOURCE"/ggml/include/*.h "$OUT/include/"
echo "$STAMP" > "$OUT/BUILD"
echo "Built llama.cpp $TAG (patched, metal, arm64) into $OUT"
