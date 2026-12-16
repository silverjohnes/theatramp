#!/bin/bash
# Собирает theatramp.app в папку с треклистом (можно переопределить THEATRAMP_APP).
# Использование: ./build.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")"

# Промежуточные продукты сборки не храним: готовая macOS-версия должна
# оставаться только в целевой папке приложения.
cleanup() {
    rm -rf .build build
}
trap cleanup EXIT

CONFIG="${1:-release}"
APP="${THEATRAMP_APP:-/Users/silver/Downloads/Новый год 2027/theatramp.app}"
BUILD_FILE="build-number.txt"
VERSION="0.1"

if [ ! -f "$BUILD_FILE" ]; then
    printf '0\n' > "$BUILD_FILE"
fi
CURRENT_BUILD="$(tr -d '[:space:]' < "$BUILD_FILE")"
case "$CURRENT_BUILD" in
    ''|*[!0-9]*) echo "Некорректный номер сборки в $BUILD_FILE: $CURRENT_BUILD" >&2; exit 1 ;;
esac
NEXT_BUILD=$((CURRENT_BUILD + 1))

swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/theatramp" "$APP/Contents/MacOS/theatramp"
cp Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $NEXT_BUILD" "$APP/Contents/Info.plist"
if [ -f Resources/AppIcon.icns ]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true
fi
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
printf '%s\n' "$NEXT_BUILD" > "$BUILD_FILE"
echo "Готово: $APP (версия $VERSION, сборка $NEXT_BUILD)"
