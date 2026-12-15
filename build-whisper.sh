#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/speech
cd .build/speech
src=whisper.cpp-1.9.5
if [[ ! -d "$src" ]]; then
  curl -fLsS --retry 3 https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v1.9.5 -o source.tgz
  tar xzf source.tgz
fi
if ! grep -q 'first_window_ready' "$src/src/whisper.cpp"; then
  (cd "$src" && patch -p0 < ../../../whisper-window.patch)
fi
for arch in x86_64 arm64; do
 cmake -S "$src" -B "$arch" -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_METAL=OFF -DGGML_OPENMP=OFF -DGGML_BLAS=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=ON -DGGML_CCACHE=OFF
 cmake --build "$arch" --target whisper-cli --config Release -j 5
done
lipo -create x86_64/bin/whisper-cli arm64/bin/whisper-cli -output whisper-cli
lipo whisper-cli -verify_arch x86_64 arm64
codesign --force --sign - whisper-cli
