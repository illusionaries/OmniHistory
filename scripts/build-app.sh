#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="WorkspaceSpotlight"
BUNDLE_ID="blog.illusion.workspacespotlight"
BUILD_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
INSTALL_MODE="false"
UNIVERSAL_MODE="false"
VERSION_OVERRIDE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --install)
            INSTALL_MODE="true"
            shift
            ;;
        --universal)
            UNIVERSAL_MODE="true"
            shift
            ;;
        --version)
            VERSION_OVERRIDE="${2:-}"
            shift 2
            ;;
        *)
            echo "Usage: $0 [--install] [--universal] [--version <semver>]" >&2
            exit 1
            ;;
    esac
done

cd "$ROOT_DIR"

if [[ ! -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    echo "==> Generating AppIcon.icns..."
    swift "$ROOT_DIR/scripts/generate-icon.swift" "$ROOT_DIR/Resources/AppIcon.icns"
fi

echo "==> Building $APP_NAME (release, universal=$UNIVERSAL_MODE)..."
# Allow extra flags such as SWIFT_BUILD_FLAGS="--disable-sandbox" in restricted environments
if [[ "$UNIVERSAL_MODE" == "true" ]]; then
    # shellcheck disable=SC2086
    swift build -c release --arch arm64 --arch x86_64 ${SWIFT_BUILD_FLAGS:-}
    # shellcheck disable=SC2086
    BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 ${SWIFT_BUILD_FLAGS:-} --show-bin-path)/$APP_NAME"
else
    # shellcheck disable=SC2086
    swift build -c release ${SWIFT_BUILD_FLAGS:-}
    # shellcheck disable=SC2086
    BIN_PATH="$(swift build -c release ${SWIFT_BUILD_FLAGS:-} --show-bin-path)/$APP_NAME"
fi

if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: Built binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

if [[ -n "$VERSION_OVERRIDE" ]]; then
    CLEAN_VERSION="${VERSION_OVERRIDE#v}"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $CLEAN_VERSION" "$APP_BUNDLE/Contents/Info.plist"
fi

if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
for lproj in "$ROOT_DIR"/Resources/*.lproj; do
    if [[ -d "$lproj" ]]; then
        cp -R "$lproj" "$APP_BUNDLE/Contents/Resources/"
    fi
done

echo "==> Signing app bundle (ad-hoc, identifier=$BUNDLE_ID)..."
codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP_BUNDLE"

echo "==> Built: $APP_BUNDLE"

if [[ "$INSTALL_MODE" == "true" ]]; then
    TARGET_DIR="$HOME/Applications"
    TARGET_APP="$TARGET_DIR/$APP_NAME.app"
    mkdir -p "$TARGET_DIR"

    # Stop running instance if present
    pkill -x "$APP_NAME" 2>/dev/null || true
    sleep 0.3

    rm -rf "$TARGET_APP"
    cp -R "$APP_BUNDLE" "$TARGET_APP"
    codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$TARGET_APP"

    # Register with LaunchServices so Spotlight recognizes the bundle immediately
    LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    if [[ -x "$LSREGISTER" ]]; then
        "$LSREGISTER" -f "$TARGET_APP"
    fi

    echo "==> Installed to: $TARGET_APP"
    echo "==> Launch with: open \"$TARGET_APP\""
fi
