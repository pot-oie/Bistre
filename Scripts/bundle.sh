#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DEST="${BISTRE_APP_DEST:-/Applications/Bistre.app}"
SIGN_IDENTITY="${BISTRE_SIGN_IDENTITY:--}"

cd "$PROJECT_DIR"

echo "==> Building Bistre (release)..."
swift build -c release

BIN_PATH="$PROJECT_DIR/.build/release/Bistre"
if [ ! -x "$BIN_PATH" ]; then
    echo "Error: compiled binary not found at $BIN_PATH"
    exit 1
fi

echo "==> Packaging $APP_DEST..."
rm -rf "$APP_DEST"
mkdir -p "$APP_DEST/Contents/MacOS" "$APP_DEST/Contents/Resources"

cp "$BIN_PATH" "$APP_DEST/Contents/MacOS/Bistre"
cp "$PROJECT_DIR/Resources/Info.plist" "$APP_DEST/Contents/Info.plist"
cp "$PROJECT_DIR/Resources/AppIcon.icns" "$APP_DEST/Contents/Resources/AppIcon.icns"

echo "==> Signing with identity: $SIGN_IDENTITY ..."
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DEST"
codesign --verify --deep --strict "$APP_DEST"

touch "$APP_DEST"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DEST" >/dev/null 2>&1 || true

echo "==> Done! Installed at $APP_DEST"
ls -lh "$APP_DEST/Contents/MacOS/Bistre" "$APP_DEST/Contents/Resources/AppIcon.icns"
