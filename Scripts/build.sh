#!/bin/bash
# Builds build/Luthier.app. Works with the command line tools alone; Xcode isn't needed.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/env.sh
# Scripts/build.sh --driver builds a separate copy that a check can operate; see TestDriver.swift.
app=build/Luthier.app flags=(--scratch-path .build)
if [ "${1:-}" = --driver ]; then app=build/driver/Luthier.app flags=(--scratch-path .build/driver -Xswiftc -DDRIVER); fi
swift build -c release --build-system native --product Luthier "${flags[@]}"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --build-system native "${flags[@]}" --show-bin-path)/Luthier" "$app/Contents/MacOS/"
cp Scripts/Info.plist "$app/Contents/"
# Its own settings, so that a check never takes part in syncing the real library.
if [ "${1:-}" = --driver ]; then sed -i '' 's/app.luthier.reader/app.luthier.driver/' "$app/Contents/Info.plist"; fi
if [ ! -f build/Luthier.icns ] || [ Scripts/icon.swift -nt build/Luthier.icns ]; then swift Scripts/icon.swift build/Luthier.iconset && iconutil -c icns build/Luthier.iconset -o build/Luthier.icns; fi
cp build/Luthier.icns Resources/dictionary.db Resources/Alice.epub Resources/Notices.txt "$app/Contents/Resources/"
cp -R Resources/*.lproj "$app/Contents/Resources/"
codesign --force --sign - "$app"
echo "$PWD/$app"
