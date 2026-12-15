#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .build dist/ClipShelf.app/Contents/{MacOS,Resources}
if test -x .build/cargo/bin/rustc; then
 export RUSTUP_HOME="$PWD/.build/rustup" CARGO_HOME="$PWD/.build/cargo"
 export PATH="$CARGO_HOME/bin:$PATH"
fi
export MACOSX_DEPLOYMENT_TARGET=13.0
rustc --test search.rs -o .build/search-tests
.build/search-tests
for arch in x86_64 arm64; do
 rustc --crate-type staticlib -O -C panic=abort --target="${arch/arm64/aarch64}-apple-darwin" search.rs -o .build/$arch.a
 swiftc -j 3 -O -module-cache-path .build/cache -target "$arch-apple-macos13.0" -import-objc-header search.h *.swift .build/$arch.a -o .build/$arch
done
app=dist/ClipShelf.app
speech=.build/speech
if [[ ! -x "$speech/whisper-cli" || build-whisper.sh -nt "$speech/whisper-cli" || whisper-window.patch -nt "$speech/whisper-cli" ]]; then ./build-whisper.sh; fi
if [[ -f "$app/Contents/Resources/ggml-small-q5_1.bin" ]]; then
  mv "$app/Contents/Resources/ggml-small-q5_1.bin" "$(mktemp -d .build/legacy-model.XXXXXX)/"
fi
cp Whisper-LICENSE.txt "$app/Contents/Resources/"
cp "$speech/whisper.cpp-1.9.5/LICENSE" "$app/Contents/Resources/whisper.cpp-LICENSE.txt"
cp "$speech/whisper-cli" "$app/Contents/MacOS/"
lipo "$app/Contents/MacOS/whisper-cli" -verify_arch x86_64 arm64
cp Info.plist "$app/Contents/"
cp ClipShelf.icns "$app/Contents/Resources/"
bin="$app/Contents/MacOS/ClipShelf"
lipo -create .build/x86_64 .build/arm64 -output "$bin"
lipo "$bin" -verify_arch x86_64 arm64
codesign --force --sign - "$app"
codesign --verify --all-architectures "$app"
if [[ "${1:-}" != "--compile-only" ]]; then
  "$bin" --test
  bash test-detection.sh
fi
