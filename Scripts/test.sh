#!/bin/bash
# Runs the tests with the command line tools alone; Xcode isn't needed.
cd "$(dirname "$0")/.." || exit 1
source Scripts/env.sh
F=/Library/Developer/CommandLineTools/Library/Developer
exec swift test --build-system native -Xswiftc -F -Xswiftc $F/Frameworks -Xlinker -F -Xlinker $F/Frameworks \
  -Xlinker -rpath -Xlinker $F/Frameworks -Xlinker -rpath -Xlinker $F/usr/lib "$@"
