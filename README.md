<div align="center">
  <img src="Assets/Reelholt.png" width="100" alt="Reelholt app icon">
  <h1>Reelholt</h1>
  <p>Download a playlist, cut a clip, or convert a folder of media on your Mac.</p>
  <p><a href="https://storevia.github.io/Reelholt/">Website</a> &nbsp; · &nbsp; <a href="https://github.com/StoreVia/Reelholt/releases/latest"><strong>Download for Mac</strong></a> &nbsp; · &nbsp; <a href="#build-from-source">Build from source</a> &nbsp; · &nbsp; <a href="CONTRIBUTING.md">Contribute</a></p>
  <p>Apple silicon &nbsp; · &nbsp; macOS 14 or later &nbsp; · &nbsp; SwiftUI</p>
</div>

![Reelholt downloader in dark mode with the media tools sidebar](docs/assets/reelholt.png)

## From link to finished file

Paste a link to inspect the available formats. **Original** keeps compatible streams intact and merges separate tracks without re-encoding. Choose another format when you need it. Precise cuts, effects and some format changes require encoding.

| Workspace | What you can do |
| --- | --- |
| Downloader | Select tracks, limit resolution or audio bitrate, and save a playlist in its own folder. |
| Queue and History | Keep tracks in order, jump to the current download, pause or retry jobs, and reveal files in Finder. |
| Editor | Scrub the filmstrip, drag trim handles, adjust speed, and export a clip or ringtone. |
| Converter and Compressor | Change containers, extract audio, and reduce video or image size. |
| Image tools and AI Studio | Crop images, isolate subjects, transcribe speech, separate vocals, and upscale images with optional local models. |

Double-click the title bar to expand or restore the window. Switch workspaces without losing the current edit.

## Supported links

![YouTube, YouTube Music, Spotify, Instagram, Facebook, X, Reddit, Pinterest, SoundCloud, Twitch, Vimeo, Snapchat and LinkedIn](docs/assets/platforms.png)

**Playlists** · YouTube, YouTube Music and Spotify. Spotify links supply public track and album information. Review the suggested YouTube Music recordings before exporting. Reelholt does not extract audio from Spotify. Matches can vary by recording and region.

**Individual links** · Instagram, Facebook, X, Reddit, Pinterest, SoundCloud, Twitch, Vimeo, Snapchat and LinkedIn, plus the services above. Availability depends on the post, region and service. A supported link does not grant permission to download it.

## Install

1. Download the DMG and its SHA-256 file from [Releases](https://github.com/StoreVia/Reelholt/releases).
2. From the download folder, run `shasum -a 256 -c Reelholt-1.0-arm64.dmg.sha256` for version 1.0. Use the matching filename for later versions.
3. Open the disk image and drag Reelholt into Applications. Builds are ad-hoc signed and have no Apple notarization. macOS may block launch. If you cannot verify the download, build from source.
4. On first launch, review the download sizes and install the required tools. Add optional modules later in **Modules**.

In Reelholt 1.0.1 and later, open **Settings → Check for Updates** to compare your version with the latest stable GitHub release. Download the new DMG, quit Reelholt and replace the app in Applications.

### What stays on your Mac

Reelholt installs private copies of Node.js, Python, yt-dlp, FFmpeg, FFprobe and Pillow under `~/Library/Application Support/Reelholt/Runtime-v1/arm64/`. Optional downloads include aria2, Whisper, Demucs and Real-ESRGAN. Some models download weights on first use. Installed tools and saved files remain after quitting.

Media processing runs locally. Fetching metadata, artwork, recordings, dependencies and models contacts external services. Spotify matching sends track searches to YouTube Music. History stores recent output paths locally. Clearing history keeps the files.

## Build from source

Use an Apple silicon Mac with Xcode 16 or later and its command-line tools installed.

```sh
git clone https://github.com/StoreVia/Reelholt.git
cd Reelholt
./build.sh
open Reelholt.app
```

Run `./build-dmg.sh` to build a verified disk image. The script can use `7zz` to inspect the contents if the system cannot mount it. See [Contributing](CONTRIBUTING.md) for tests and releases.

## Responsible use

Use Reelholt only when you have the necessary rights, permissions and authorization under the service's terms and applicable law. Public access alone is insufficient. Do not use Reelholt to defeat DRM, paywalls, authentication, geographic restrictions or other access controls. Do not copy or distribute private or copyrighted material without authorization. See [YouTube's terms](https://www.youtube.com/static?template=terms) and [Spotify's terms](https://www.spotify.com/legal/end-user-agreement/), and check the terms of any other service you use.

Reelholt is independent of the services shown here. Names and marks identify compatibility and belong to their respective owners. Third-party tools, codecs and models have their own licenses and usage conditions.

The software is provided as is, without warranty to the extent permitted by law. Keep backups of original files. You are responsible for your use and for material you process or share. Nothing here limits rights or obligations that cannot legally be excluded.

For rights concerns, [open an issue](https://github.com/StoreVia/Reelholt/issues/new) with the affected repository path or release and a brief explanation. Keep personal information and private media out of public issues. For formal copyright notices, use [GitHub's copyright process](https://docs.github.com/en/site-policy/content-removal-policies/dmca-takedown-policy).

No general license to reuse, modify or redistribute Reelholt's original code or artwork is granted. Rights granted by GitHub's terms, applicable law and third-party licenses remain unaffected.
