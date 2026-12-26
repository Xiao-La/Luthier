# From the macOS 27 SDK on, SwiftUI's @State needs a plug-in that only ships with Xcode.
# Without Xcode, or before its license has been agreed to, build against the newest earlier SDK.
if ! xcodebuild -version >/dev/null 2>&1 || ! xcrun swift --version >/dev/null 2>&1; then
  export DEVELOPER_DIR=/Library/Developer/CommandLineTools
  for v in 26.5 26.4 26 15.2; do
    sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX$v.sdk
    [ -d "$sdk" ] && export SDKROOT=$sdk && break
  done
fi
