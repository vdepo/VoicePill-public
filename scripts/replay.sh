#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export VP_SERIES="$PWD/.cache/perf/${1:?series}" VP_COUNT="${2:-3}" VP_CASES="${3:-A,B,C,C2}"
mkdir -p "$VP_SERIES"
test ! -e "$VP_SERIES/events.jsonl"
git rev-parse HEAD > "$VP_SERIES/sha"
swift test -c release --enable-swift-testing --disable-xctest -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing --filter dictationReplay
test -s "$VP_SERIES/events.jsonl"
