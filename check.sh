#!/usr/bin/env bash
# Zero-token single-shot verification for VoicePill (quiet on success, first error + context on failure).
set -uo pipefail
cd "$(dirname "$0")"

run_step() {
    local label="$1"
    shift
    local log
    log=$(mktemp)
    if "$@" >"$log" 2>&1; then
        echo "OK: $label"
        rm -f "$log"
    else
        echo "FAIL: $label"
        grep -n -m 1 -E "error:|failed|fatal error" -A 15 "$log" || tail -n 20 "$log"
        rm -f "$log"
        exit 1
    fi
}

run_step "swift build" swift build
if [ "${1:-}" = "--test" ] || [ "${1:-}" = "-t" ]; then
    run_step "swift test" swift test
fi
