#!/usr/bin/env bash
# Карта символов Swift-файла с номерами строк (для точечного read_file StartLine/EndLine).
# Использование: ./scripts/symbols.sh Sources/VoicePill/App/AppState.swift [фильтр]
f="$1"; flt="${2:-}"
grep -nE '^\s*(@MainActor\s+)?((public|private|fileprivate|internal|final|nonisolated|static|override|@objc|@Published)\s+)*(func|class|struct|enum|actor|protocol|extension|init|var|let|case)\b|// MARK:' "$f" \
  | grep -vE '^\s*[0-9]+:\s{8,}(let|var|case) ' | sed -E 's/\{\s*$//' | { [ -n "$flt" ] && grep -i "$flt" || cat; } | cut -c1-140
