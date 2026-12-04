# Contributing to BurnISO

Thanks for helping out.

## Reporting bugs

[Open an issue](https://github.com/aihackyou/BurnISO/issues/new/choose) using the bug report template. The most useful details:

- the macOS version and Mac model
- the exact ISO (file name, and for Windows its version such as 26H2)
- the write mode (Windows or raw) and which options were on
- the text from the log panel at the bottom of the BurnISO window

## Suggesting features

Use the feature request template and describe what you're trying to do.

## Pull requests

1. Fork the repository and create a branch.
2. Build with `./build_app.sh` (use `BUNDLE_WIMLIB=0` for quicker builds while you work on the interface).
3. Test with a real USB drive. For changes to the write path, test at least one Windows ISO and one Linux ISO.
4. Keep the code style consistent with the surrounding Swift code, and describe what you tested in the pull request.

**Be careful with anything that chooses or erases disks.** Every change there needs a clear explanation of why it can't hit the wrong drive.

By contributing, you agree that your contributions are licensed under the MIT licence.
