#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/ChatTests"; rmdir "$tmp"' EXIT
sources=(app/TensorFoldQwen4/{ChatHistory,HistoryContext,ModelDiscovery,AssistantState}.swift)
if command -v xcrun >/dev/null; then
    compiler=(xcrun --sdk macosx swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)")
    sources+=(app/TensorFoldQwen4/OfficeReader.swift)
else
    compiler=(swiftc)
fi
"${compiler[@]}" -swift-version 5 "${sources[@]}" \
    tests/{ChatTests,ContextTests,ModelTests,AssistantTests}.swift -o "$tmp/ChatTests"
"$tmp/ChatTests"
