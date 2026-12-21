# Contributing to Reelholt

Start with an [issue](https://github.com/StoreVia/Reelholt/issues) describing the problem, the expected result and the smallest way to reproduce it. Include your macOS version, processor and Reelholt version. For download problems, identify the service and link type. Remove account information, signed URLs and personal paths.

## Local development

Use Xcode 16 or later. The test suite also needs Python 3.13, FFmpeg and FFprobe on your PATH. The installer tests use local fixtures. Run the build first because the setup tests use the compiled helper.

```sh
./build.sh
(cd backend && python3.13 -m unittest)
bash Tests/setup.sh
bash Tests/queue.sh
bash Tests/workspace.sh
```

Run the workspace test from a logged-in Mac session to exercise native window resizing. Use a temporary output folder and media you have permission to process.

## Pull requests

- Keep each change focused. Add a regression test for a bug or a short verification procedure for visual changes.
- Preserve original media by default. Check cancellation, failed exports and filename collisions.
- Keep source files free of comments and trailing whitespace. Use descriptive names and put design notes in the pull request.
- Submit only code and assets you have the right to share. Identify the source and license of new dependencies or assets. Do not commit downloaded media, builds, runtime tools, credentials or model weights.
- Do not submit features that bypass DRM, subscription checks, authentication or access restrictions. Avoid collecting private data or introducing telemetry.
- Be respectful. Never publish credentials, private logs or sensitive vulnerability details in an issue. Use GitHub's private vulnerability reporting feature if available.

By submitting a contribution, you confirm you have authority to grant the maintainers permission to use, modify and distribute it as part of Reelholt. Discuss any different terms before submitting.

## Website

GitHub Pages serves `docs/` from `main`. Preview it with `python3 -m http.server 8000 --directory docs`. Use relative asset paths so links work under `/Reelholt/`. The download button falls back to the GitHub Releases page if the latest release cannot be fetched.

## Releases

The version is stored in [Info.plist](Info.plist). Update both the marketing version and build number for a new release. Use a numeric marketing version such as `1.0` or `1.0.1`.

A push to `main` that changes more than documentation runs the [macOS release workflow](.github/workflows/release.yml). It builds the Apple silicon application, validates the disk image and publishes a new version with a SHA-256 file. Existing releases are left intact. Maintainers can also run the workflow manually on `main`.

For a local release check, run `./build-dmg.sh`. Verify the app launches, first-run setup finishes, a small export succeeds and quitting stops its workers. Keep signing credentials outside the repository.
