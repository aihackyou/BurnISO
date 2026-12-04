<p align="center">
  <img src="docs/images/logo.png" alt="BurnISO logo: a hooded corgi holding a lighter and a burning disc" width="220">
</p>

<p align="center">
  <b>Make bootable USB drives on your Mac, from Windows, Linux and other ISO images.</b><br>
  by AI Hack You
</p>

<p align="center">
  <a href="https://github.com/aihackyou/BurnISO/releases/latest"><img src="https://img.shields.io/github/v/release/aihackyou/BurnISO?label=download&color=1c73f5" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-111111?logo=apple" alt="macOS 13 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon-M1%2B-111111" alt="Apple silicon">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/aihackyou/BurnISO?color=fa8521" alt="MIT licence"></a>
</p>

---

BurnISO is a free, native macOS app that writes `.iso` and `.img` files to USB flash drives and makes them bootable. It handles Windows 10 and 11 installers properly, which a plain disk copy doesn't, and it writes Linux and other images byte for byte.

<p align="center"><img src="docs/images/screenshot.png" alt="BurnISO main window with a Windows 11 ISO loaded, its checksum verified, and the Windows installer options on the right" width="760"></p>

## Features

- **Windows 10 and 11 installers that boot.** BurnISO formats the drive as FAT32, copies the installer, and splits `install.wim` files larger than 4 GB automatically. The drive boots on UEFI PCs, including ones with Secure Boot.
- **Linux and other images.** Ubuntu, Fedora, Debian, Alpine, Raspberry Pi OS and other hybrid ISOs are written byte for byte.
- **Picks the right mode by itself.** It detects what kind of image you chose; you can still override it.
- **Windows setup options:**
  - remove the Windows 11 TPM, Secure Boot, RAM and CPU checks
  - create a local account (no Microsoft account needed)
  - skip the privacy questions
  - turn off automatic BitLocker encryption
- **Verifies what it wrote.** It reads the drive back and compares it with the image, which catches faulty or fake drives.
- **Checksum check.** Paste the SHA-256, SHA-1 or MD5 from the download page to confirm the ISO isn't corrupted.
- **Clear progress:** percentage, speed, time remaining and elapsed time, also shown on the Dock icon. You get a notification when it's done.
- **Hard to pick the wrong disk.** It only lists external drives and hides the disk holding the ISO. Drives over 256 GB are hidden unless you ask. It always asks you to confirm before erasing.
- **Nothing else to install.** wimlib is built in, so you don't need Homebrew or the Terminal.

## Requirements

- A Mac with Apple silicon (M1 or later). Intel Macs aren't supported.
- macOS 13 Ventura or later.
- A USB flash drive of 8 GB or more for Windows installers. **Everything on it will be erased.**

## Install

1. Download `BurnISO-<version>.dmg` from the [latest release](https://github.com/aihackyou/BurnISO/releases/latest).
2. Open it and drag **BurnISO** onto **Applications**.

   <img src="docs/images/dmg-window.png" alt="The BurnISO disk image window with an arrow from BurnISO to Applications" width="500">

3. Eject the disk image, then open BurnISO from Applications.
4. **First launch only:** BurnISO isn't notarized by Apple, so macOS says it can't verify it.
   1. Click **Done**.
   2. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
   3. Confirm with your password or Touch ID.

### Full Disk Access (only for Linux and other raw images)

Windows ISOs work right away. To write Linux and other images byte for byte, macOS requires **Full Disk Access**, and it never asks for it by itself. BurnISO's welcome screen walks you through it; you can reopen it from **Help → BurnISO Setup Guide**.

1. Click **Open Full Disk Access…** in BurnISO.
2. Turn on **BurnISO** in the list. If it isn't there, click **+** and choose BurnISO from Applications.
3. Click **Quit & Reopen**.

> **After updating BurnISO:** macOS treats each new version as a different app. If Linux images stop working after an update, open the Full Disk Access list, select BurnISO and remove it with **–**, then add it again.

## How to use

1. **Choose an image.** Click *Choose…* or drag an `.iso` or `.img` onto the window. You can paste its checksum to verify it.
2. **Pick the USB drive.**
3. **Check the write mode.** It's set automatically. For Windows, look at the options on the right.
4. Click **Erase & Burn** and confirm.

When it finishes, the drive is ejected and ready. Boot the PC from USB, usually by pressing F12, F11, F8 or Esc at power-on, depending on the PC maker.

## FAQ

**Does it work with Windows 11 24H2, 25H2 and 26H2?** Yes. The Windows setup options use an answer file that Windows Setup copies into the new installation, the same method Rufus uses. If the local-account option doesn't work for you, please [open an issue](https://github.com/aihackyou/BurnISO/issues/new/choose) with the exact Windows version.

**macOS says the disk isn't readable after a Linux burn.** That's normal; Linux uses file systems macOS can't read. Click **Ignore** or **Eject**.

**Will a Windows drive boot on an old BIOS-only PC?** No. Windows drives boot in UEFI mode, which covers practically every PC made since about 2012.

**Why is the Windows copy slow?** Check that the drive and port are USB 3. A USB 2 adapter or hub limits you to about 30 MB/s. In macOS, **System Information → USB** shows the drive's link speed.

**I cancelled a burn. Is the drive broken?** No, it's just incomplete. Burn it again, or erase it in Disk Utility.

**Why isn't it on the Mac App Store?** It needs direct access to disks and system tools (`diskutil`, `hdiutil`, `authopen`), which the App Store sandbox doesn't allow.

## Building from source

```bash
git clone https://github.com/aihackyou/BurnISO.git
cd BurnISO
./build_app.sh     # build/BurnISO.app
./make_dmg.sh      # dist/BurnISO-<version>.dmg
```

You need an Apple silicon Mac and Xcode or the Command Line Tools (`xcode-select --install`). See [docs/BUILDING.md](docs/BUILDING.md) for signing, the project layout and how it works, and [docs/RELEASING.md](docs/RELEASING.md) for publishing a new version.

## Contributing

Bug reports, ideas and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Licence

BurnISO is released under the [MIT Licence](LICENSE). © 2026 AI Hack You.

The app includes [wimlib](https://wimlib.net), unmodified, under the GPLv3 and LGPLv3. Its licence texts and full source code ship inside the app. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Disclaimer

BurnISO erases the drive you choose. Double-check the drive before you confirm. The software is provided as is, without warranty; see the licence.

Windows is a trademark of Microsoft Corporation. BurnISO isn't affiliated with or endorsed by Microsoft or Apple.
