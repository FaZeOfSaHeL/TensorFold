#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/ChatTests" "$tmp/GitHubTests"; rmdir "$tmp"' EXIT
sources=(app/TensorFoldQwen4/{ChatHistory,HistoryContext,ModelDiscovery,AssistantState,CloudHistory,ChatCommands,LivePlan,LiveLink,TableData,DownloadTelemetry}.swift)
if command -v xcrun >/dev/null; then
    compiler=(xcrun --sdk macosx swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)")
    sources+=(app/TensorFoldQwen4/OfficeReader.swift)
    "${compiler[@]}" -swift-version 5 app/TensorFoldQwen4/GitHubAPI.swift tests/GitHubTests.swift -o "$tmp/GitHubTests"
    "$tmp/GitHubTests"
else
    compiler=(swiftc)
fi
"${compiler[@]}" -swift-version 5 "${sources[@]}" \
    tests/{ChatTests,ContextTests,ModelTests,AssistantTests,CloudTests,TableDataTests,CommandTests,DownloadTests}.swift -o "$tmp/ChatTests"
"$tmp/ChatTests"
