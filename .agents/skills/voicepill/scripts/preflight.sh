#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../../../.." && pwd)"
cd "$ROOT_DIR"

echo "==> Git status"
git status --short

echo "==> Static invariants check (Sources/)"
FAIL=0
if grep -rnE '@State\b|\.task(\(| \{|\(id:)' Sources/ >/dev/null 2>&1; then
    echo "ERROR: Forbidden @State or .task found:"
    grep -rnE '@State\b|\.task(\(| \{|\(id:)' Sources/
    FAIL=1
fi
if grep -rnE 'as!\s+(AXUIElement|AXValue)' Sources/ | grep -v 'PasteService.swift' >/dev/null 2>&1; then
    echo "ERROR: Unsafe force cast to AXUIElement/AXValue (use PasteService guarded helpers / CFGetTypeID):"
    grep -rnE 'as!\s+(AXUIElement|AXValue)' Sources/ | grep -v 'PasteService.swift'
    FAIL=1
fi
if [ "$FAIL" -ne 0 ]; then
    exit 1
fi
echo "OK: Invariants clean"

if [ "${1:-}" = "--ship" ]; then
    echo "==> Running full test suite"
    ./scripts/run_tests.sh
    echo "==> Building, signing, installing, launching VoicePill.app"
    (pkill -x VoicePill || true)
    ./scripts/build_app.sh
    ditto ./build/VoicePill.app /Applications/VoicePill.app
    codesign --verify --deep --strict /Applications/VoicePill.app
    open /Applications/VoicePill.app
    echo "OK: VoicePill.app shipped and running"
fi
