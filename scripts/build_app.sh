#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="VoicePill"
BUILD_DIR="$ROOT_DIR/build"
if [[ "${1:-}" == "--candidate" ]]; then
    mkdir -p "$ROOT_DIR/.cache/perf"
    BUILD_DIR="$(mktemp -d "$ROOT_DIR/.cache/perf/candidate.XXXXXXXX")"
fi
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"

cd "$ROOT_DIR"
swift build -c release --arch arm64 -Xlinker -dead_strip
BIN_DIR="$(swift build -c release --arch arm64 -Xlinker -dead_strip --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
strip -x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

# Copy any SwiftPM resource bundles if present
for bundle in "$BIN_DIR/"*.bundle; do
    if [ -d "$bundle" ]; then
        cp -R "$bundle" "$APP_BUNDLE/Contents/Resources/"
    fi
done

# Stamp macOS 15.0 minos (Sequoia+) / current SDK (27.2) so Sequoia can launch and macOS 26/27 enables Liquid Glass chrome & traffic lights
SDK_VER="$(xcrun --show-sdk-version 2>/dev/null || echo 27.2)"
vtool -set-build-version macos 15.0 "$SDK_VER" -replace \
    -output "$APP_BUNDLE/Contents/MacOS/$APP_NAME" \
    "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

# Prefer a stable local signing identity if present so TCC permissions survive rebuilds
SIGN_IDENTITY="-"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "VoicePill"; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F\" '/VoicePill/{print $2; exit}')"
fi

codesign --force --deep --sign "$SIGN_IDENTITY" --identifier com.voicepill.app "$APP_BUNDLE"
echo "Built $APP_BUNDLE (sdk=$SDK_VER, sign=$SIGN_IDENTITY)"
