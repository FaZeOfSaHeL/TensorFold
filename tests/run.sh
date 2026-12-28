#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/ChatTests"; rmdir "$tmp"' EXIT
xcrun swiftc -swift-version 5 app/TensorFoldQwen4/{ChatHistory,HistoryContext}.swift \
    tests/{ChatTests,ContextTests}.swift -o "$tmp/ChatTests"
"$tmp/ChatTests"
