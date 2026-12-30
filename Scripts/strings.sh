#!/bin/bash
# Checks the translations in Resources/*.lproj against the texts in the code, for the Mac and the touch interface: none missing, none left over.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/env.sh
sdk=${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)} touch=System/iOSSupport
extract() { # name, further flags
  local out=$PWD/.build/strings/$1; shift
  # Compiled anew each time, as only then the compiler writes down the texts.
  rm -rf "$out" && mkdir -p "$out/found"
  swift build -c debug --build-system native --product Luthier --scratch-path "$out/build" -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$out/found" "$@" >"$out/log" 2>&1 || { cat "$out/log"; exit 1; }
}
extract mac & mac=$!
extract touch --triple arm64-apple-ios26.0-macabi \
  -Xswiftc "-F$sdk/$touch/System/Library/Frameworks" -Xswiftc "-I$sdk/$touch/usr/lib/swift" -Xcc "-iframework$sdk/$touch/System/Library/Frameworks" \
  -Xlinker "-F$sdk/$touch/System/Library/Frameworks" -Xlinker "-L$sdk/$touch/usr/lib/swift" & other=$!
wait $mac; wait $other
python3 Scripts/strings.py .build/strings/*/found
