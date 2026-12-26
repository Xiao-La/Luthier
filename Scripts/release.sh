#!/bin/bash
# Builds an app for Apple silicon and Intel, and packs it as build/Luthier-<version>.dmg to give to others.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/env.sh
Scripts/build.sh >/dev/null &
main=$!
other=x86_64; [ "$(uname -m)" = x86_64 ] && other=arm64
flags=(-c release --build-system native --product Luthier --triple "$other-apple-macosx15.0" --scratch-path ".build/$other")
swift build "${flags[@]}"
wait $main
app=build/Luthier.app version=$(plutil -extract CFBundleShortVersionString raw Scripts/Info.plist)
binary=$(swift build "${flags[@]}" --show-bin-path)/Luthier
lipo -create "$app/Contents/MacOS/Luthier" "$binary" -output build/Luthier-universal
mv build/Luthier-universal "$app/Contents/MacOS/Luthier"
strip -x "$app/Contents/MacOS/Luthier"
codesign --force --sign "${SIGN:--}" "$app"
rm -rf build/dmg && mkdir build/dmg
cp -R "$app" build/dmg/ && ln -s /Applications build/dmg/Applications
hdiutil create -quiet -volname Luthier -srcfolder build/dmg -ov -format UDZO "build/Luthier-$version.dmg"
rm -rf build/dmg
lipo -archs "$app/Contents/MacOS/Luthier"
ls -lh "build/Luthier-$version.dmg"
