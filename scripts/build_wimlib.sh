#!/bin/bash
# Builds a self-contained (statically linked) Apple silicon wimlib-imagex to bundle inside
# BurnISO.app, so end users don't need Homebrew. The result is cached in third_party/wimlib/;
# run with FORCE=1 to rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="1.14.5"
MD5="047a769d07d5415d90b45ecf51c1e4d5"     # wimlib-1.14.5.tar.gz (as published by SlackBuilds.org)
URL="https://wimlib.net/downloads/wimlib-${VERSION}.tar.gz"

DIR="third_party/wimlib"
TARBALL="$DIR/wimlib-${VERSION}.tar.gz"
OUT="$DIR/wimlib-imagex"

if [[ -x "$OUT" && "${FORCE:-0}" != "1" ]]; then
    echo "==> wimlib-imagex ${VERSION} already built ($OUT)"
    exit 0
fi

if [[ "$(uname -m)" != "arm64" ]]; then
    echo "error: build on an Apple silicon Mac (BurnISO targets Apple silicon only)" >&2
    exit 1
fi

mkdir -p "$DIR"
if [[ ! -f "$TARBALL" ]]; then
    echo "==> Downloading wimlib ${VERSION}…"
    curl -fL --retry 3 -o "$TARBALL.part" "$URL"
    mv "$TARBALL.part" "$TARBALL"
fi

ACTUAL="$(md5 -q "$TARBALL")"
if [[ "$ACTUAL" != "$MD5" ]]; then
    echo "error: checksum mismatch for $TARBALL" >&2
    echo "       expected $MD5, got $ACTUAL. Deleting it; run again to re-download." >&2
    rm -f "$TARBALL"
    exit 1
fi

echo "==> Building wimlib-imagex ${VERSION} (static, arm64)…"
SRC="$DIR/src"
rm -rf "$SRC"
mkdir -p "$SRC"
tar -xzf "$TARBALL" -C "$SRC" --strip-components 1

# wimlib's configure insists on pkg-config even though this build (no FUSE, no NTFS-3G) uses
# no external libraries. Macs don't ship pkg-config, so unless Homebrew's is installed, give
# configure a stand-in that reports a recent version and "not installed" for every package.
if ! command -v pkg-config >/dev/null 2>&1; then
    STUB_DIR="$(pwd)/$DIR/pkgconfig-stub"
    mkdir -p "$STUB_DIR"
    cat > "$STUB_DIR/pkg-config" <<'STUB'
#!/bin/sh
for arg in "$@"; do
    case "$arg" in
        --version) echo "0.29.2"; exit 0 ;;
        --atleast-pkgconfig-version*) exit 0 ;;
    esac
done
exit 1
STUB
    chmod +x "$STUB_DIR/pkg-config"
    export PKG_CONFIG="$STUB_DIR/pkg-config"
    export PATH="$STUB_DIR:$PATH"
fi

(
    cd "$SRC"
    export MACOSX_DEPLOYMENT_TARGET=13.0
    ./configure \
        --prefix="$PWD/_install" \
        --disable-shared --enable-static \
        --without-fuse --without-ntfs-3g \
        --disable-dependency-tracking \
        CFLAGS="-O2 -arch arm64" LDFLAGS="-arch arm64" > configure.log 2>&1 \
        || { tail -30 configure.log; echo "error: configure failed (full log: $SRC/configure.log)" >&2; exit 1; }
    make -j"$(sysctl -n hw.ncpu)" > make.log 2>&1 \
        || { tail -30 make.log; echo "error: make failed (full log: $SRC/make.log)" >&2; exit 1; }
    make install > /dev/null
)

cp "$SRC/_install/bin/wimlib-imagex" "$OUT"
strip -x "$OUT"

# Must only depend on libraries that ship with macOS.
if otool -L "$OUT" | tail -n +2 | grep -vE '^[[:space:]]*(/usr/lib/|/System/)'; then
    echo "error: wimlib-imagex links to non-system libraries (listed above)" >&2
    exit 1
fi

# Licence texts for redistribution (wimlib-imagex is GPLv3+, libwim is LGPLv3+).
mkdir -p "$DIR/licenses"
cp "$SRC"/COPYING* "$DIR/licenses/" 2>/dev/null || true

"$OUT" --version | head -1
echo "==> Built $OUT"
