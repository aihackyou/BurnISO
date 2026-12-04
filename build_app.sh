#!/bin/bash
# Builds build/BurnISO.app (Apple silicon) with wimlib bundled inside.
#   ./build_app.sh                  build the app
#   BUNDLE_WIMLIB=0 ./build_app.sh  skip bundling wimlib (faster while developing)
#   SIGN_IDENTITY="name" ./build_app.sh   sign with a specific certificate
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="BurnISO"
EXEC="BurnISO"
APP="build/${APP_NAME}.app"

if [[ "$(uname -m)" != "arm64" ]]; then
    echo "error: BurnISO is built for Apple silicon. Build it on an Apple silicon Mac." >&2
    exit 1
fi

echo "==> Compiling (release, arm64)…"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "==> Assembling ${APP}…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp "$BIN_DIR/$EXEC" "$APP/Contents/MacOS/$EXEC"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/Mascot.png Resources/Logo.png "$APP/Contents/Resources/"

if [[ "${BUNDLE_WIMLIB:-1}" == "1" ]]; then
    ./scripts/build_wimlib.sh
    cp third_party/wimlib/wimlib-imagex "$APP/Contents/Helpers/wimlib-imagex"
    # GPL/LGPL: ship the licence texts and the unmodified source with the app.
    LIC="$APP/Contents/Resources/Licenses/wimlib"
    mkdir -p "$LIC"
    cp third_party/wimlib/licenses/* "$LIC/" 2>/dev/null || true
    cp third_party/wimlib/wimlib-*.tar.gz "$LIC/"
    cat > "$LIC/README.txt" <<'TXT'
BurnISO includes wimlib-imagex (https://wimlib.net), used unmodified to split and
verify Windows install images. wimlib-imagex is licensed under the GNU GPL v3 or later,
and the wimlib library under the GNU LGPL v3 or later; see the COPYING files here.
The complete corresponding source code is included in this folder (wimlib-*.tar.gz).
TXT
    echo "==> Bundled wimlib-imagex"
else
    echo "==> Skipping wimlib (BUNDLE_WIMLIB=0); Windows ISOs over 4 GB will need: brew install wimlib"
fi

# Sign. macOS ties privacy permissions (Full Disk Access) to the signature. An ad-hoc signature
# changes on every build, so the permission is lost each time; a certificate keeps it.
# Order: $SIGN_IDENTITY, then a Developer ID / Apple Development certificate, then a self-signed
# "BurnISO Dev" certificate (see README), then ad-hoc as a last resort.
IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
    IDENTITIES="$(security find-identity -p codesigning 2>/dev/null || true)"
    for pattern in "Developer ID Application" "Apple Development" "BurnISO Dev"; do
        IDENTITY="$(printf '%s\n' "$IDENTITIES" | grep -m1 "\"$pattern" | sed -E 's/.*"(.*)".*/\1/' || true)"
        [[ -n "$IDENTITY" ]] && break
    done
fi
SIGN="${IDENTITY:--}"

if [[ "$SIGN" == "-" ]]; then
    echo "==> Ad-hoc signing (no certificate found)"
    echo "    Full Disk Access must be re-granted after every rebuild. A free \"BurnISO Dev\""
    echo "    certificate avoids that (see README)."
else
    echo "==> Signing with: $SIGN"
fi
# Sign nested code first, then the app itself.
if [[ -f "$APP/Contents/Helpers/wimlib-imagex" ]]; then
    codesign --force --sign "$SIGN" "$APP/Contents/Helpers/wimlib-imagex"
fi
codesign --force --sign "$SIGN" "$APP"
codesign --verify --strict "$APP"
touch "$APP"   # make Finder pick up the new icon

echo
echo "Built: $(pwd)/$APP  ($(lipo -archs "$APP/Contents/MacOS/$EXEC"))"
echo "Run:   open \"$APP\""
