#!/bin/zsh
# Builds whisper-cli from whisper.cpp v1.7.5 with the changes in patches/. Needs Xcode command line tools and CMake.
#   WHISPER_SOURCE   an existing git clone of whisper.cpp, for offline builds (it is copied, never changed)
#   WORK             where to build (default: build/whisper)
set -eu
ROOT="${0:A:h:h}"
COMMIT=51c6961c7b64b406833f4b6a4a20e67142f69225 # v1.7.5
WORK=${WORK:-$ROOT/build/whisper}; SRC="$WORK/src"
rm -rf "$SRC" "$WORK/out"; mkdir -p "$SRC" "$ROOT/assets"
git -C "$SRC" init --quiet
git -C "$SRC" fetch --quiet --depth 1 "${WHISPER_SOURCE:-https://github.com/ggml-org/whisper.cpp.git}" "$COMMIT"
git -C "$SRC" -c advice.detachedHead=false checkout --quiet FETCH_HEAD
[ "$(git -C "$SRC" rev-parse HEAD)" = "$COMMIT" ] || { echo "Unexpected whisper.cpp commit"; exit 1; }
git -C "$SRC" apply --check "$ROOT/patches/whisper.cpp-1.7.5.patch"
git -C "$SRC" apply "$ROOT/patches/whisper.cpp-1.7.5.patch"
# The prefix map keeps this Mac's folder names out of the binary.
cmake -S "$SRC" -B "$WORK/out" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
  -DGGML_NATIVE=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -DCMAKE_C_FLAGS="-ffile-prefix-map=$WORK=whisper" -DCMAKE_CXX_FLAGS="-ffile-prefix-map=$WORK=whisper" >"$WORK/cmake.log"
cmake --build "$WORK/out" --target whisper-cli --parallel "${JOBS:-6}" >>"$WORK/cmake.log" 2>&1 || { tail -30 "$WORK/cmake.log"; exit 1; }
cp "$WORK/out/bin/whisper-cli" "$ROOT/assets/whisper-cli"
strip -x "$ROOT/assets/whisper-cli"
codesign --force --sign - "$ROOT/assets/whisper-cli"
cp "$SRC/LICENSE" "$ROOT/assets/Whisper-LICENSE.txt"
echo "Built $ROOT/assets/whisper-cli"
