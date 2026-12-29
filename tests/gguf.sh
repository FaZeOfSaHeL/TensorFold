#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest=build/stories260K.gguf
curl -fsSL --retry 3 'https://huggingface.co/ggml-org/models/resolve/499bc8821c6b12b4e53c5bffcb21ec206f212d81/tinyllamas/stories260K.gguf' -o "$dest"
echo "270cba1bd5109f42d03350f60406024560464db173c0e387d91f0426d3bd256d  $dest" | shasum -a 256 -c -
framework="$PWD/build-apple/llama.xcframework/macos-arm64_x86_64"
xcrun --sdk macosx swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" -swift-version 5 \
  -F "$framework" -framework llama -Xlinker -rpath -Xlinker "$framework" \
  app/TensorFoldQwen4/{GGUFSession,ModelDiscovery}.swift tests/GGUFTests.swift -o build/gguf-tests
build/gguf-tests "$dest"
