#!/bin/bash
# Native AVFoundation integration using synthetic audio only. Requires ffmpeg.
set -euo pipefail
cd "$(dirname "$0")/.."
fixtures="$PWD/.cache/perf/file-integration"
mkdir -p "$fixtures"
export VOICEPILL_TEST_VIDEO="$fixtures/two-tracks.mp4"
export VOICEPILL_TEST_OFFSET_AUDIO="$fixtures/offset-tone.m4a"
if [[ ! -s "$VOICEPILL_TEST_VIDEO" ]]; then
    ffmpeg -loglevel error -nostdin -n -f lavfi -i color=black:s=64x64:d=5 \
        -f lavfi -i sine=frequency=440:duration=5:sample_rate=48000 \
        -itsoffset 2 -f lavfi -i sine=frequency=550:duration=3:sample_rate=48000 \
        -map 0:v -map 1:a -map 2:a -c:v libx264 -c:a aac "$VOICEPILL_TEST_VIDEO"
fi
if [[ ! -s "$VOICEPILL_TEST_OFFSET_AUDIO" ]]; then
    ffmpeg -loglevel error -nostdin -n -itsoffset 2 -f lavfi \
        -i sine=frequency=550:duration=3:sample_rate=48000 -c:a aac "$VOICEPILL_TEST_OFFSET_AUDIO"
fi
./scripts/run_tests.sh "${1:-StreamingMediaTests|TranscriptionQueueTests|TranscriptExporterTests}"
