#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache" MACOSX_DEPLOYMENT_TARGET=14
tmp=$(mktemp -d "$PWD/.build/window.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
cp backend/platforms.json "$tmp/"
sed 's/@main struct Reelholt/struct Reelholt/' Sources/Reelholt.swift > "$tmp/Reelholt.swift"
sed 's/let prefs = UserDefaults.standard/let prefs = UserDefaults(suiteName:"ReelholtTests-"+UUID().uuidString)!/' Sources/Queue.swift > "$tmp/Queue.swift"
swiftc -D REELHOLT_TEST "$tmp/Reelholt.swift" "$tmp/Queue.swift" Sources/{Workspace,Artwork,Setup,Timeline,Editor,Studio,Preferences,Playlist}.swift Tests/WorkspaceSmoke.swift -o "$tmp/check"
for f in node/bin/node python/bin/python3 downloader/lib/yt_dlp/__init__.py downloader/lib/certifi/cacert.pem ffmpeg/bin/ffmpeg ffmpeg/bin/ffprobe webp/lib/PIL/__init__.py; do
    mkdir -p "$tmp/tools/$(dirname "$f")"
    touch "$tmp/tools/$f"
    chmod +x "$tmp/tools/$f"
    echo test > "$tmp/tools/${f%%/*}/version"
done
REELHOLT_TEST_ROOT="$tmp/tools" HOME="$tmp" "$tmp/check"
