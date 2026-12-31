#!/bin/bash
set -euo pipefail

cd -P "$(dirname "$0")/.."
SIGN_IDENTITY="${BISTRE_SIGN_IDENTITY:--}"
fail() { echo "Error: $*" >&2; exit 1; }

# The destination and executable identity are a pair. Packaging never installs.
[[ $# -le 1 ]] || fail "Usage: $0 [dev|release]"
case "${1-dev}" in
    dev)
        CONFIG=debug
        NAME="Bistre Dev"
        IDENTIFIER=dev.bistre.invoke.dev
        ;;
    release)
        CONFIG=release
        NAME=Bistre
        IDENTIFIER=dev.bistre.invoke
        ;;
    *) fail "Usage: $0 [dev|release]" ;;
esac
APP_DEST="$PWD/dist/$NAME.app"
[[ -z "${BISTRE_APP_DEST:-}" || "${BISTRE_APP_DEST:-}" == "$APP_DEST" ]] ||
    fail "Custom install paths are disabled. Unset BISTRE_APP_DEST and use $0 [dev|release]."
[[ ! -L dist ]] || fail "dist must not be a symbolic link."
mkdir -p dist

check_destination() {
    [[ ! -L "$APP_DEST" ]] || fail "Refusing a symbolic link at $APP_DEST"
    [[ -e "$APP_DEST" ]] || return 0
    local existing
    existing=$(plutil -extract CFBundleIdentifier raw "$APP_DEST/Contents/Info.plist" 2>/dev/null) ||
        fail "Unrecognized bundle at $APP_DEST"
    [[ "$existing" == "$IDENTIFIER" ]] || fail "Unexpected bundle identifier at $APP_DEST"
    if /usr/sbin/lsof -t "$APP_DEST/Contents/MacOS/$NAME" >/dev/null 2>&1; then
        fail "Quit the copy at $APP_DEST before rebuilding it."
    fi
}
check_destination
echo "==> Building $NAME ($CONFIG)..."
swift build -c "$CONFIG" -j "${BISTRE_BUILD_JOBS:-2}"
BIN_PATH="$PWD/.build/$CONFIG/Bistre"
[[ -x "$BIN_PATH" ]] || fail "Compiled binary not found at $BIN_PATH"
SPARKLE_FW="$(find "$PWD/.build/artifacts" -maxdepth 6 -name Sparkle.framework -type d -print -quit)"
[[ -n "$SPARKLE_FW" ]] || fail "Missing Sparkle.framework"

STAGE=$(mktemp -d "$PWD/dist/.bundle.XXXXXX")
APP="$STAGE/$NAME.app"
cleanup() {
    if [[ -d "$STAGE/previous.app" && ! -e "$APP_DEST" ]]; then
        mv "$STAGE/previous.app" "$APP_DEST" || return
    fi
    if [[ ! -e "$STAGE/previous.app" || -d "$APP_DEST" ]]; then
        rm -rf "$STAGE"
    fi
}
trap cleanup EXIT

mkdir -p "$APP/Contents/"{MacOS,Resources,Frameworks}
cp "$BIN_PATH" "$APP/Contents/MacOS/$NAME"
PLIST="$APP/Contents/Info.plist"
cp Resources/Info.plist "$PLIST"
if [[ "$CONFIG" == debug ]]; then
    plutil -replace CFBundleIdentifier -string "$IDENTIFIER" "$PLIST"
    for key in CFBundleName CFBundleDisplayName CFBundleExecutable; do
        plutil -replace "$key" -string "$NAME" "$PLIST"
    done
    for key in SUFeedURL SUPublicEDKey SUEnableAutomaticChecks SUAutomaticallyUpdate; do
        plutil -remove "$key" "$PLIST"
    done
fi
[[ "$(plutil -extract CFBundleIdentifier raw "$PLIST")" == "$IDENTIFIER" ]] || fail "Wrong app identity"
SHORT_VER=$(plutil -extract CFBundleShortVersionString raw "$PLIST")
[[ "$SHORT_VER" == "$(plutil -extract CFBundleVersion raw "$PLIST")" ]] || fail "Bundle versions differ"
if [[ "${GITHUB_REF:-}" == refs/tags/v* ]]; then
    [[ "$CONFIG" == release && "$GITHUB_REF" == "refs/tags/v$SHORT_VER" ]] || fail "Release tag and bundle do not match"
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
ditto Resources/WebUILocales "$APP/Contents/Resources/WebUILocales"
FW="$APP/Contents/Frameworks/Sparkle.framework"
ditto "$SPARKLE_FW" "$FW"
for component in XPCServices/Installer.xpc XPCServices/Downloader.xpc Autoupdate Updater.app; do
    codesign --force --sign "$SIGN_IDENTITY" "$FW/Versions/B/$component"
done
for component in "$FW" "$APP"; do
    codesign --force --sign "$SIGN_IDENTITY" "$component"
done
codesign --verify --deep --strict "$APP"

check_destination
if [[ -d "$APP_DEST" ]]; then mv "$APP_DEST" "$STAGE/previous.app"; fi
mv "$APP" "$APP_DEST"
echo "==> Built $APP_DEST ($IDENTIFIER, $SHORT_VER)"
