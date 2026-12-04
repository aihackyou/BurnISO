# Changelog

## 1.2 (2026-12)

First public release.

- Windows 10 and 11 installers: FAT32 drive, automatic splitting of `install.wim` files over 4 GB, file-by-file verification.
- Linux and other images: byte-for-byte raw write and verification through Apple's `authopen`.
- Windows setup options: remove Windows 11 requirements, create a local account, skip privacy questions, turn off automatic BitLocker. The answer file now goes in `sources\$OEM$\$$\Panther\unattend.xml`, so the local-account option works on 24H2 and later.
- wimlib is built into the app, so Homebrew isn't needed.
- First-launch welcome screen that guides you through Full Disk Access (only Linux and raw images need it).
- DMG with the drag-to-Applications window.
- Checksum check (SHA-256, SHA-1, MD5), progress with time remaining, Dock badge, notifications.
- Apple silicon only.
