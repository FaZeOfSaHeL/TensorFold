#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
curl -fsSL --retry 3 'https://github.com/ggml-org/llama.cpp/releases/download/b13791/llama-b13791-xcframework.zip' -o build/llama.zip
echo "d84b62a546768d49d15a88a2a50ec5e3d899dbb27a8d7c88e6b8f06c43b39c3d  build/llama.zip" | shasum -a 256 -c -
ditto -x -k build/llama.zip .
lipo build-apple/llama.xcframework/ios-arm64/llama.framework/llama -verify_arch arm64
