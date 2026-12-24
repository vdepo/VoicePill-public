#!/usr/bin/env bash
# Тихий запуск длинных команд: при успехе — 1-3 строки итога, при ошибке — только суть.
# Использование: ./scripts/quiet.sh ./scripts/run_tests.sh [Filter] | ./scripts/quiet.sh ./scripts/build_app.sh
# Полный лог всегда в .cache/last_run.log (читать grep-ом при необходимости).
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p .cache
LOG=.cache/last_run.log
"$@" >"$LOG" 2>&1; rc=$?
if [ $rc -eq 0 ]; then
  echo "OK (rc=0): $*"
  grep -E "Test run with .* (passed|failed)|tests? passed|Built .*app|Executed" "$LOG" | tail -n 3
else
  echo "FAIL (rc=$rc): $*  | полный лог: $LOG"
  { grep -nE "error:|ERROR|✘|failed|Fatal|fatal error|Issue recorded|Expectation failed" "$LOG" \
      | grep -v "^.*warning:" | awk '!seen[$0]++' | head -n 25; } || true
  [ "$(grep -cE 'error:|✘|failed' "$LOG")" -eq 0 ] && tail -n 20 "$LOG"
fi
exit $rc
