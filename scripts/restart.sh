#!/usr/bin/env bash
set -euo pipefail

# Quick clean restart of VoicePill without manual pkill chains.
DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP="$DIR/build/VoicePill.app"

pkill -x VoicePill 2>/dev/null || true
sleep 0.3
if [[ -d "$APP" ]]; then
  open -a "$APP"
  echo "Restarted: $APP"
else
  echo "ERROR: $APP not found (run ./scripts/build_app.sh first)" >&2
  exit 1
fi
