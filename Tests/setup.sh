#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache" MACOSX_DEPLOYMENT_TARGET=14
tmp=$(mktemp -d "$PWD/.build/setup.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
cp Reelholt.app/Contents/Resources/setup-runner "$tmp/"
cat > "$tmp/bootstrap.sh" <<'SCRIPT'
set -eu
echo "$1" >> "$3/order"
if [[ "$1" == python && ! -e "$3/retry" ]]; then
    touch "$3/retry"
    echo "Simulated network failure"
    exit 1
fi
case "$1" in
    node) files="bin/node" ;;
    python) files="bin/python3" ;;
    downloader) files="lib/yt_dlp/__init__.py lib/certifi/cacert.pem" ;;
    ffmpeg) files="bin/ffmpeg bin/ffprobe" ;;
    webp) files="lib/PIL/__init__.py" ;;
    aria2) files="bin/aria2c" ;;
    demucs) files="lib/demucs/__init__.py lib/numpy/__init__.py" ;;
    whisper) files="lib/whisper/__init__.py" ;;
    *) exit 1 ;;
esac
cd "$2"
for f in $files; do
    mkdir -p "package/$(dirname "$f")"
    touch "package/$f"
    chmod +x "package/$f"
done
echo test > package/version
SCRIPT
swiftc -D REELHOLT_TEST Sources/Setup.swift Tests/SetupSmoke.swift -o "$tmp/check"
REELHOLT_TEST_ROOT="$tmp/runtime" "$tmp/check"
python3.13 Tests/setup.py
