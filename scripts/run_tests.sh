#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

# 1. Static AGENTS.md invariants check (macOS 26/27 CommandLineTools safety)
if grep -rnE '@State\b|\.task(\(| \{|\(id:)' Sources/ >/dev/null 2>&1; then
    echo "ERROR: Forbidden @State or .task modifier found in Sources/:"
    grep -rnE '@State\b|\.task(\(| \{|\(id:)' Sources/
    exit 1
fi

# 2. Run Swift Testing suite (native Testing.framework in CLT; no Xcode/XCTest required)
PLUGIN_FLAGS=()
CLT_TESTING_PLUGINS="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
if [ -d "$CLT_TESTING_PLUGINS" ]; then
    PLUGIN_FLAGS=(-Xswiftc -plugin-path -Xswiftc "$CLT_TESTING_PLUGINS")
fi

if [ "${1:-}" != "" ]; then
    swift test --enable-swift-testing --disable-xctest ${PLUGIN_FLAGS[@]+"${PLUGIN_FLAGS[@]}"} --filter "$1"
else
    swift test --enable-swift-testing --disable-xctest ${PLUGIN_FLAGS[@]+"${PLUGIN_FLAGS[@]}"}
fi
