#!/bin/bash
# Compiles the iPhone and iPad interface as a Mac app (Catalyst), to check it without Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/env.sh
sdk=${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)} touch=System/iOSSupport
flags=(-c release --build-system native --product Luthier --triple "arm64-apple-ios26.0-macabi" --scratch-path ".build/touch" -Xswiftc -DDRIVER
  -Xswiftc "-F$sdk/$touch/System/Library/Frameworks" -Xswiftc "-I$sdk/$touch/usr/lib/swift" -Xcc "-iframework$sdk/$touch/System/Library/Frameworks"
  -Xlinker "-F$sdk/$touch/System/Library/Frameworks" -Xlinker "-L$sdk/$touch/usr/lib/swift")
swift build "${flags[@]}"
app=build/touch/Luthier.app
rm -rf "$app" && mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build "${flags[@]}" --show-bin-path)/Luthier" "$app/Contents/MacOS/"
cp -R Resources/* "$app/Contents/Resources/"
sed -e 's/app.luthier.reader/app.luthier.touch/' -e 's/15.0/26.0/' -e 's|<key>NSHighRes|<key>UIDeviceFamily</key><array><integer>2</integer></array><key>NSHighRes|' Scripts/Info.plist > "$app/Contents/Info.plist"
codesign --force --sign - "$app"
