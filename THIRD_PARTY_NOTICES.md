# Third-party notices

## wimlib 1.14.5

- Website: https://wimlib.net
- Source: https://wimlib.net/downloads/wimlib-1.14.5.tar.gz
- Licences: `wimlib-imagex` is GNU GPL v3 or later; the wimlib library is GNU LGPL v3 or later.
- How BurnISO uses it: BurnISO runs `wimlib-imagex` as a separate program to split Windows `install.wim` files larger than 4 GB (FAT32's file size limit) and to verify the split parts. It isn't linked into BurnISO's own code.
- Changes: none. `scripts/build_wimlib.sh` downloads the official release, checks its MD5 checksum and builds it as is.

Every BurnISO DMG includes, in `BurnISO.app/Contents/Resources/Licenses/wimlib/`:
- wimlib's licence files (`COPYING*`)
- the complete corresponding source code (`wimlib-1.14.5.tar.gz`)

That satisfies the GPL's requirement to provide source code alongside the binary. Because wimlib-imagex is a separate program, BurnISO's own code can use the MIT licence.

## Artwork

The BurnISO logo, mascot and app icon are © 2026 AI Hack You and are covered by the MIT licence in [LICENSE](LICENSE).
