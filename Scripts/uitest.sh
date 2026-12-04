#!/bin/zsh
# Clicks through lães's critical flows on the iPhone simulator, on sample data (-demo), and fails if one breaks.
#   Scripts/uitest.sh                         all flows, on the first available iPhone simulator
#   SIM="iPhone 17 Pro" Scripts/uitest.sh     on a simulator of your choice (name or UDID)
#   Scripts/uitest.sh testCompleteTask        one flow
set -euo pipefail
cd "$(dirname "$0")/.."

sim=${SIM:-$(xcrun simctl list devices available | grep -m1 -oE 'iPhone[^(]*\(([0-9A-F-]{36})\)' | grep -oE '[0-9A-F-]{36}')}
[[ -n $sim ]] || { echo "No iPhone simulator found. Install one in Xcode › Settings › Components." >&2; exit 1; }
[[ $sim =~ ^[0-9A-F-]{36}$ ]] && dest="id=$sim" || dest="name=$sim"
only=LaesiOSUITests${1:+/CriticalFlowsTests/$1}

xcodegen generate -q
xcodebuild test -scheme LaesiOS -destination "platform=iOS Simulator,$dest" -derivedDataPath build/dd-uitest \
  -only-testing:"$only" -resultBundlePath "build/uitest-$(date +%Y%m%d-%H%M%S).xcresult" -quiet
echo "All critical flows passed."
