#!/bin/bash
# Builds build/Luthier-<version>.ipa for iPhone and iPad, without a signature: whoever installs it signs it with their own Apple ID.
# Needs Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw Scripts/Info.plist) out=$PWD/build/ipa
rm -rf "$out/Payload" && mkdir -p "$out/Payload"
xcodebuild -quiet -project iOS/Luthier.xcodeproj -scheme Luthier -configuration Release -destination generic/platform=iOS \
  -derivedDataPath "$out/derived" CODE_SIGNING_ALLOWED=NO DEVELOPMENT_TEAM= build
cp -R "$out/derived/Build/Products/Release-iphoneos/Luthier.app" "$out/Payload/"
strip -x "$out/Payload/Luthier.app/Luthier"
rm -f "build/Luthier-$version.ipa"
(cd "$out" && zip -qry "../Luthier-$version.ipa" Payload)
rm -rf "$out/Payload"
ls -lh "build/Luthier-$version.ipa"
