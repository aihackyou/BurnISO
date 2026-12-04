# Building BurnISO

## Requirements

- An Apple silicon Mac with macOS 13 or later
- Xcode, or the Command Line Tools (`xcode-select --install`)

The first build downloads wimlib 1.14.5 from wimlib.net, checks its MD5 checksum and compiles it (about a minute). The result is cached in `third_party/wimlib/`, which git ignores.

```bash
./build_app.sh                    # build/BurnISO.app
./make_dmg.sh                     # dist/BurnISO-<version>.dmg (builds the app first)
SKIP_BUILD=1 ./make_dmg.sh        # DMG from the existing build/BurnISO.app
BUNDLE_WIMLIB=0 ./build_app.sh    # skip wimlib for quick interface work
FORCE=1 scripts/build_wimlib.sh   # rebuild wimlib
```

- `make_dmg.sh` asks Finder to arrange the DMG window. The first time, macOS asks whether your terminal may control Finder: allow it. If that step fails or times out (90 seconds), the DMG still works, just with a plain window.
- `BUNDLE_WIMLIB=0` builds can't split Windows `install.wim` files over 4 GB unless wimlib is installed with Homebrew (`brew install wimlib`).
- The `ld: warning: search path ... not found` lines from the Command Line Tools are harmless.

## Signing

BurnISO isn't signed with an Apple Developer ID or notarized. Users approve the first launch in **System Settings → Privacy & Security → Open Anyway**.

macOS ties Full Disk Access to the app's signature. `build_app.sh` picks a signing identity in this order:

1. `SIGN_IDENTITY="name" ./build_app.sh`
2. a "Developer ID Application" or "Apple Development" certificate, if you have one
3. a self-signed certificate named **BurnISO Dev**
4. otherwise, ad hoc

**Ad-hoc signatures change with every build**, so Full Disk Access has to be granted again after each rebuild or update. Releases built by the GitHub Action are signed ad hoc. For a local build that keeps the permission, create a self-signed certificate once:

1. Open **Keychain Access → Keychain Access menu → Certificate Assistant → Create a Certificate…**
2. Name: `BurnISO Dev`, Identity Type: *Self Signed Root*, Certificate Type: *Code Signing*. Click **Create**.
3. Rebuild. The scripts sign the app, the bundled wimlib and the DMG with it.
4. Back it up (right-click it in Keychain Access → Export, as .p12).

## How it works

**Windows installers** (`WindowsWriter` in `BurnEngine.swift`)
1. `diskutil eraseDisk "MS-DOS FAT32" <label> MBR`
2. Mounts the ISO read-only with `hdiutil` and copies every file, flushing every 128 MB.
3. If `sources/install.wim` is over 4 GiB (FAT32's limit), `wimlib-imagex split` writes `install.swm` parts of up to 3800 MiB. Windows Setup supports split images natively.
4. If any Windows options are on, it writes an answer file to `sources\$OEM$\$$\Panther\unattend.xml`. Setup copies this into `C:\Windows\Panther` on the new installation, so the specialize and oobeSystem passes (local account, privacy, BitLocker) apply. A root `autounattend.xml` is added only for the windowsPE pass (the Windows 11 requirements bypass), because Setup doesn't carry over a root answer file without a windowsPE section.
5. Verification remounts the drive, compares every file with the ISO while bypassing the cache, and runs `wimlib-imagex verify` on split images.

**Raw images** (`RawWriter`)
1. Blocks automounting of the drive with a DiskArbitration mount-approval callback (`MountBlocker.swift`).
2. Gets the user's authorization for `sys.openfile.readwrite./dev/rdiskN` and has Apple's `/usr/libexec/authopen` open the raw device. The file descriptor comes back over a socket (`DiskAuthorizer.swift`), the same approach Raspberry Pi Imager uses. The write itself needs Full Disk Access.
3. Writes in 4 MB chunks, flushes with `F_FULLFSYNC`, reads it back and compares.

## Project layout

```
Sources/BurnISO/
  BurnISOApp.swift       app entry, About panel, Help menu, image loading
  ContentView.swift      main window (steps, progress, options panel)
  WelcomeView.swift      first-launch screen and Full Disk Access guide
  BurnViewModel.swift    UI state, burn lifecycle, notifications, sleep prevention
  BurnEngine.swift       RawWriter and WindowsWriter
  DiskAuthorizer.swift   authorization + authopen, returns a writable raw-disk handle
  Permissions.swift      Full Disk Access check, opens System Settings
  ISOInspector.swift     mounts the ISO, detects Windows and its architecture
  DiskManager.swift      external disk listing, mount points
  MountBlocker.swift     DiskArbitration automount blocker
  Unattend.swift         Windows answer file generator
  Options.swift          saved options
  Checksum.swift         streaming MD5 / SHA-1 / SHA-256
  ProgressTracker.swift  percentage, smoothed speed, time remaining
  Shell.swift            async Process helpers, tool paths
Resources/               Info.plist, app icon, logo, mascot, DMG background
scripts/build_wimlib.sh  downloads, verifies and builds wimlib-imagex (static, arm64)
build_app.sh             builds build/BurnISO.app
make_dmg.sh              builds dist/BurnISO-<version>.dmg
.github/workflows/       release workflow (builds and attaches the DMG)
```
