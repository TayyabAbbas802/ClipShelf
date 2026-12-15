#!/bin/bash
set -eu
cd "$(dirname "$0")"
test -f .build/speech/ggml-small-q5_1.bin || { echo "Place a verified model fixture in .build/speech first"; exit 1; }
mkdir -p .build/transfer
sed '/^struct SpeechOptions/,$d' SpeechModel.swift | sed 's@FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)\[0\]@FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)@;s/UserDefaults.standard/defaults/g;s/URLSession.shared.downloadTask/fixtureSession.downloadTask/g' > .build/transfer/main.swift
grep -q 'let destination = FileManager.default.temporaryDirectory' .build/transfer/main.swift
grep -q 'fixtureSession.downloadTask' .build/transfer/main.swift
cat Tests/DownloadFixture.swift >> .build/transfer/main.swift
swiftc -module-cache-path .build/cache .build/transfer/main.swift -o .build/transfer/test
.build/transfer/test
