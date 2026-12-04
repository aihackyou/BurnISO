# Releasing a new version

Publishing a GitHub release makes the **Release DMG** workflow build BurnISO on GitHub's Apple silicon Mac and attach `BurnISO-<version>.dmg` and its `.sha256` checksum to the release. It takes about 5 minutes.

## Steps

1. **Bump the version** in `Resources/Info.plist`:
   - `CFBundleShortVersionString`: the public version, for example `1.3`
   - `CFBundleVersion`: a build number, increase it by 1
2. **Update `CHANGELOG.md`.**
3. Commit and push:
   ```bash
   git commit -am "BurnISO 1.3"
   git push
   ```
4. On GitHub, go to **Releases → Draft a new release**:
   - **Tag:** `v1.3`. Type it and choose *Create new tag on publish*. It must match `CFBundleShortVersionString`, or the workflow stops with an error.
   - **Title:** `BurnISO 1.3`
   - **Notes:** copy them from the changelog. A template is below.
5. Click **Publish release**. Watch the **Actions** tab; when the workflow is done, the DMG appears under the release's *Assets*.

To test a build without publishing, open **Actions → Release DMG → Run workflow**. The DMG is then attached to that run as an artifact.

## Signing note

Builds from GitHub are signed ad hoc. That's fine for the first launch (Open Anyway), but macOS treats every new version as a different app, so users who write Linux images must turn Full Disk Access on again after updating. The README tells them how.

To avoid that, build on your Mac with your **BurnISO Dev** certificate (`./make_dmg.sh`) and upload `dist/BurnISO-<version>.dmg` to the release by hand. If you do, delete the asset the workflow attached, or skip the workflow by building first and publishing afterwards.

## Release notes template

```markdown
## Download

**[BurnISO-1.3.dmg](https://github.com/aihackyou/BurnISO/releases/download/v1.3/BurnISO-1.3.dmg)**: Apple silicon Mac, macOS 13 or later.

First launch: macOS can't verify BurnISO because it isn't notarized. Open **System Settings → Privacy & Security** and click **Open Anyway**.

Updating and writing Linux images? Remove BurnISO from **Full Disk Access** and add it again.

## What's new

- …

## Checksum

SHA-256 is in `BurnISO-1.3.dmg.sha256` (check it with `shasum -a 256 BurnISO-1.3.dmg`).
```
