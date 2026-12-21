#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=Reelholt.app/Contents
mkdir -p "$app/MacOS" "$app/Resources" .build
export MACOSX_DEPLOYMENT_TARGET=14.0
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache"
swiftc Sources/Cutout.swift -o "$app/Resources/cutout"
swiftc Sources/Pictures.swift -o "$app/Resources/pictures"
if [ -d "$app/Resources/__pycache__" ]; then
    find "$app/Resources/__pycache__" -name '*.pyc' -type f -delete
    rmdir "$app/Resources/__pycache__"
fi
icons=".build/Reelholt.iconset"
mkdir -p "$icons"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/Reelholt.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    double=$((size*2))
    sips -z "$double" "$double" Assets/Reelholt.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
swift Assets/PackIcon.swift "$icons" "$app/Resources/Reelholt.icns"
clang -Wall -Wextra Sources/SetupRunner.c -o "$app/Resources/setup-runner"
cp backend/bootstrap.sh backend/install.py backend/spotify.py backend/platforms.json backend/studio.py backend/engine.py backend/heic.py backend/media.py backend/supervisor.py "$app/Resources/"
cp Info.plist "$app/"
swiftc -parse-as-library Sources/Workspace.swift Sources/Artwork.swift Sources/Setup.swift Sources/Reelholt.swift Sources/Timeline.swift Sources/Preferences.swift Sources/Queue.swift Sources/Studio.swift Sources/Editor.swift Sources/Playlist.swift -o "$app/MacOS/Reelholt"
codesign --force --sign - Reelholt.app
