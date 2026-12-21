#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache" MACOSX_DEPLOYMENT_TARGET=14
tmp=$(mktemp -d "$PWD/.build/queue.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
cp backend/platforms.json "$tmp/"
cp backend/{engine,supervisor,media,studio,spotify}.py "$tmp/"
sed -e 's/@main struct Reelholt/struct Reelholt/' Sources/Reelholt.swift > "$tmp/Reelholt.swift"
sed -e 's/let prefs = UserDefaults.standard/let prefs = UserDefaults(suiteName:"ReelholtTests-"+UUID().uuidString)!/' Sources/Queue.swift > "$tmp/Queue.swift"
swiftc -D REELHOLT_TEST Sources/Workspace.swift Sources/Artwork.swift Sources/Setup.swift "$tmp/Reelholt.swift" "$tmp/Queue.swift" Sources/{Timeline,Editor,Studio,Preferences,Playlist}.swift Tests/QueueSmoke.swift -o "$tmp/check"
ffmpeg -v error -f lavfi -i testsrc2=size=320x240:rate=24 -f lavfi -i sine -t 3 "$tmp/input.mp4"
mkdir -p "$tmp/tools/python/bin" "$tmp/tools/ffmpeg/bin"
ln -s "$(command -v python3.13)" "$tmp/tools/python/bin/python3"
for tool in ffmpeg ffprobe; do ln -s "$(command -v "$tool")" "$tmp/tools/ffmpeg/bin/$tool"; done
REELHOLT_TEST_ROOT="$tmp/tools" HOME="$tmp" "$tmp/check" "$tmp"
