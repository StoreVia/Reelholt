#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
arch=$(lipo -archs Reelholt.app/Contents/MacOS/Reelholt)
name="Reelholt-$version-$arch.dmg"
tmp=$(mktemp -d "$PWD/.build/dmg.XXXXXX")
mount="$tmp/mount"
mounted=no
cleanup() {
    if [[ "$mounted" == yes ]]; then
        hdiutil detach "$mount" || return
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT
mkdir "$tmp/image" "$mount"
ditto --noqtn --noextattr --norsrc Reelholt.app "$tmp/image/Reelholt.app"
ln -s /Applications "$tmp/image/Applications"
codesign --verify --strict --deep "$tmp/image/Reelholt.app"
if ! hdiutil create -fs HFS+ -volname Reelholt -srcfolder "$tmp/image" -format UDZO -imagekey zlib-level=9 "$tmp/$name"; then
    if [[ "${GITHUB_ACTIONS:-}" == true ]]; then exit 1; fi
    hdiutil makehybrid -hfs -hfs-volume-name Reelholt -o "$tmp/raw.dmg" "$tmp/image"
    hdiutil convert "$tmp/raw.dmg" -format UDZO -imagekey zlib-level=9 -o "$tmp/$name"
fi
hdiutil verify "$tmp/$name"
if hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$tmp/$name"; then
    mounted=yes
    test "$(readlink "$mount/Applications")" = /Applications
    contents="$mount"
else
    test "$(7zz x -so "$tmp/$name" Reelholt/Applications)" = /Applications
    7zz x -o"$tmp/extracted" "$tmp/$name" >/dev/null
    contents="$tmp/extracted/Reelholt"
    test -L "$contents/Applications"
fi
codesign --verify --strict --deep --verbose=2 "$contents/Reelholt.app"
for binary in MacOS/Reelholt Resources/{cutout,pictures,setup-runner}; do
    test -x "$contents/Reelholt.app/Contents/$binary"
done
diff -qr Reelholt.app "$contents/Reelholt.app"
mv "$tmp/$name" "$name"
ls -lh "$name"
shasum -a 256 "$name"
