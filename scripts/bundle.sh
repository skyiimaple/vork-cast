#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CONFIG="release"
if [[ "${1:-}" == "--debug" ]]; then
  CONFIG="debug"
fi

echo "Building Vorkcast ($CONFIG)..."
swift build -c "$CONFIG" --product Vorkcast

BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)/Vorkcast"
APP_DIR="$ROOT_DIR/dist/Vorkcast.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

if [[ ! -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  echo "Generating AppIcon.icns..."
  swift "$ROOT_DIR/scripts/generate_icon.swift"
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/Vorkcast"
chmod +x "$MACOS_DIR/Vorkcast"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
cp "$ROOT_DIR/Resources/file-viewer.html" "$RESOURCES_DIR/file-viewer.html"

SIGN_IDENTITY="${VORKCAST_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  if security find-identity -v -p codesigning | grep -q '"Vorkcast Local Dev"'; then
    if security dump-trust-settings -d 2>/dev/null | grep -q "Vorkcast Local Dev"; then
      SIGN_IDENTITY="Vorkcast Local Dev"
    else
      echo "Warning: 'Vorkcast Local Dev' is missing System trust (required by macOS TCC)." >&2
      echo "Please run ./scripts/setup-signing.sh in Terminal once, then re-run ./scripts/bundle.sh." >&2
      SIGN_IDENTITY="-"
    fi
  else
    SIGN_IDENTITY="-"
  fi
fi

if [[ "$SIGN_IDENTITY" == "-" ]]; then
  echo "Ad-hoc signing $APP_DIR (run ./scripts/setup-signing.sh once so macOS TCC permissions persist across rebuilds)..."
else
  echo "Signing $APP_DIR with '$SIGN_IDENTITY'..."
fi
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"
touch "$APP_DIR"

echo "Done: $APP_DIR"
echo "Run with: open \"$APP_DIR\""
