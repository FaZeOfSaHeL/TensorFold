#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/ChatTests"; rmdir "$tmp"' EXIT
if command -v xcrun >/dev/null; then
    compiler=$(xcrun --find swiftc)
else
    compiler=$(command -v swiftc)
fi
"$compiler" -swift-version 5 app/TensorFoldQwen4/{ChatHistory,HistoryContext}.swift \
    tests/{ChatTests,ContextTests}.swift -o "$tmp/ChatTests"
"$tmp/ChatTests"
