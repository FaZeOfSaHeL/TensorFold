#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/ChatTests"; rmdir "$tmp"' EXIT
if command -v xcrun >/dev/null; then
    compiler=(xcrun --sdk macosx swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)")
else
    compiler=(swiftc)
fi
"${compiler[@]}" -swift-version 5 app/TensorFoldQwen4/{ChatHistory,HistoryContext,ModelDiscovery}.swift \
    tests/{ChatTests,ContextTests,ModelTests}.swift -o "$tmp/ChatTests"
"$tmp/ChatTests"
