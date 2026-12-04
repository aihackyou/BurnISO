#!/bin/bash
# Builds dist/BurnISO-<version>.dmg: the classic "drag BurnISO to Applications" window.
# Apple silicon only. Not notarized (no Developer ID): first launch needs
# System Settings → Privacy & Security → Open Anyway (the window background says so).
#   SKIP_BUILD=1 ./make_dmg.sh   reuse an existing build/BurnISO.app
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="BurnISO"
APP="build/${APP_NAME}.app"

if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
    ./build_app.sh
fi
[[ -d "$APP" ]] || { echo "error: $APP not found" >&2; exit 1; }
if [[ ! -x "$APP/Contents/Helpers/wimlib-imagex" ]]; then
    echo "error: $APP has no bundled wimlib. Build it with ./build_app.sh (not BUNDLE_WIMLIB=0)." >&2
    exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
VOLNAME="${APP_NAME}"
DMG="dist/${APP_NAME}-${VERSION}.dmg"
WORK="build/dmg"
RW="$WORK/rw.dmg"

echo "==> Preparing disk image contents…"
rm -rf "$WORK"
mkdir -p "$WORK/stage/.background" dist
ditto "$APP" "$WORK/stage/${APP_NAME}.app"
ln -s /Applications "$WORK/stage/Applications"
# One HiDPI-aware TIFF (1x + 2x) so the background is sharp on Retina screens.
tiffutil -cathidpicheck Resources/dmg-background.png Resources/dmg-background@2x.png \
    -out "$WORK/stage/.background/background.tiff" >/dev/null

# Detach any leftover mount with the same name (e.g. from an interrupted run).
if [[ -d "/Volumes/$VOLNAME" ]]; then
    hdiutil detach "/Volumes/$VOLNAME" -force >/dev/null || true
fi

echo "==> Creating writable image…"
hdiutil create -srcfolder "$WORK/stage" -volname "$VOLNAME" -fs HFS+ \
    -format UDRW -size 200m "$RW" >/dev/null
MOUNT_DIR="$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | grep -o '/Volumes/.*$' | head -1)"
[[ -n "$MOUNT_DIR" ]] || { echo "error: could not mount $RW" >&2; exit 1; }
DISK_NAME="$(basename "$MOUNT_DIR")"

echo "==> Arranging the window…"
# Finder needs Automation permission for the terminal the first time (macOS asks).
# Give up after 90 s so an unanswered permission prompt (e.g. on a CI runner) can't hang the build.
if ! perl -e 'alarm shift; exec @ARGV' 90 osascript <<APPLESCRIPT
tell application "Finder"
    tell disk "$DISK_NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 860, 548}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 112
        set text size of viewOptions to 13
        set background picture of viewOptions to file ".background:background.tiff"
        set position of item "${APP_NAME}.app" of container window to {170, 205}
        set position of item "Applications" of container window to {490, 205}
        close
        open
        update without registering applications
        delay 2
        close
    end tell
end tell
APPLESCRIPT
then
    echo "warning: Finder layout failed (allow your terminal to control Finder in"
    echo "         System Settings → Privacy & Security → Automation, then rerun)."
    echo "         The DMG still works, just without the custom window."
fi

chmod -Rf go-w "$MOUNT_DIR" || true
SetFile -a C "$MOUNT_DIR" 2>/dev/null || true   # custom icon flag, harmless if SetFile is absent
sync
hdiutil detach "$MOUNT_DIR" >/dev/null || hdiutil detach "$MOUNT_DIR" -force >/dev/null

echo "==> Compressing…"
rm -f "$DMG"
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null
rm -rf "$WORK"

# Sign the DMG with the same identity as the app if there is a real certificate.
IDENTITY="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1 || true)"
if [[ -n "$IDENTITY" ]]; then
    codesign --force --sign "$IDENTITY" "$DMG" && echo "==> Signed DMG with: $IDENTITY"
fi

echo
echo "Created: $(pwd)/$DMG ($(du -h "$DMG" | cut -f1))"
