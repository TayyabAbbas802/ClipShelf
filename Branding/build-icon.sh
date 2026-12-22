#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/macpromo/MacClip.iconset
cd .build/macpromo
swift -module-cache-path ../cache ../../Branding/Icon.swift
for size in 16 32 128 256 512; do
    cp "icon-$size.png" "MacClip.iconset/icon_${size}x${size}.png"
    cp "icon-$((size*2)).png" "MacClip.iconset/icon_${size}x${size}@2x.png"
done
iconutil -c icns MacClip.iconset -o ../../MacClip.icns
cp icon-1024.png icon.png
