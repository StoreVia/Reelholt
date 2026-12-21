#!/bin/bash
set -euo pipefail
umask 077
module=$1
stage=$2
root=$3
arch=$4
mkdir -p "$stage/package" "$stage/temp"
export TMPDIR="$stage/temp"
export HOME="$stage/temp" XDG_CACHE_HOME="$stage/temp/cache"
cd "$stage"
fetch() {
    curl -q --fail --location --proto '=https' --proto-redir '=https' --retry 2 --connect-timeout 20 --max-time 1200 --progress-bar -o "$2" "$1"
}
verify() {
    echo "Verifying archive…"
    [[ "$digest" =~ ^[a-fA-F0-9]{64}$ ]] || { echo 'Missing SHA-256 checksum.'; exit 1; }
    printf '%s  archive\n' "$digest" | /usr/bin/shasum -a 256 -c -
}
case "$module" in
node)
    cpu=arm64
    if [[ "$arch" == x86_64 ]]; then cpu=x64; fi
    echo 'Checking the Node.js 24 LTS release…'
    fetch https://nodejs.org/dist/latest-v24.x/SHASUMS256.txt sums
    file=$(awk -v cpu="$cpu" '$2 ~ ("^node-v24[.][0-9]+[.][0-9]+-darwin-" cpu "[.]tar[.]gz$") {print $2;exit}' sums)
    [[ -n "$file" ]] || { echo 'No matching Node.js build found.'; exit 1; }
    version=${file#node-}
    version=${version%%-darwin*}
    digest=$(awk -v name="$file" '$2==name {print $1;exit}' sums)
    echo "Downloading Node.js ${version}…"
    fetch "https://nodejs.org/dist/$version/$file" archive
    verify
    echo 'Unpacking Node.js…'
    /usr/bin/tar -xzf archive -C package --strip-components 1 "${file%.tar.gz}/bin/node" "${file%.tar.gz}/LICENSE"
    package/bin/node -v > package/version
    ;;
python)
    cpu=aarch64
    if [[ "$arch" == x86_64 ]]; then cpu=x86_64; fi
    echo 'Checking standalone CPython releases…'
    repo=https://github.com/astral-sh/python-build-standalone/releases
    fetch "$repo/latest/download/SHA256SUMS" sums
    file=$(awk -v cpu="$cpu" '{sub(/^\*/, "", $2); if ($2 ~ ("^cpython-3[.]12[.][0-9]+[+][0-9]+-" cpu "-apple-darwin-install_only[.]tar[.]gz$")) {print $2;exit}}' sums)
    [[ -n "$file" ]] || { echo 'No standalone Python 3.12 build found for this Mac.'; exit 1; }
    tag=${file#*+}
    tag=${tag%%-*}
    digest=$(awk -v name="$file" '{sub(/^\*/, "", $2); if ($2==name) {print $1;exit}}' sums)
    echo 'Downloading Python…'
    fetch "$repo/download/$tag/$file" archive
    verify
    echo 'Unpacking and testing Python…'
    /usr/bin/tar -xzf archive -C package --strip-components 1
    package/bin/python3 -I -B -c 'import sys, ssl, pip, sqlite3, lzma; print(sys.version.split()[0])' > package/version
    ;;
*)
    export PATH="$root/python/bin:$root/node/bin:$PATH"
    exec "$root/python/bin/python3" -I -B -u "$REELHOLT_RESOURCES/install.py" "$module" "$stage" "$arch"
    ;;
esac
