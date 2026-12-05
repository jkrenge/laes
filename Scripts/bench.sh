#!/bin/zsh
# Profiles the Mac app on sample data: from just after launch, a fixed mix of what people do (switch views, open a task and a note,
# page the weeks, type a search), and prints how long the main thread was busy, with where that time went.
#   Scripts/bench.sh                 6 rounds on a heavy account (-demoScale 4)
#   Scripts/bench.sh 10 1            10 rounds on the plain sample data
#   Scripts/bench.sh 6 4 weeks       only paging the weeks (steps: views, weeks, search)
#   Scripts/bench.sh 6 4 views,search 400   with 400 notes instead of 20 per scale step
# An optimized build (-O) of the Debug configuration, which has the -bench and -demoScale switches. Quits a running
# lães first: the bench uses the same app id. Traces and exports are kept in build/bench.
set -euo pipefail
cd "$(dirname "$0")/.."
rounds=${1:-6}; scale=${2:-4}; steps=${3:-views,weeks,search}; notes=${4:-$((20 * scale))}
xcodegen generate -q
xcodebuild build -scheme Laes -destination 'platform=macOS' -derivedDataPath build/dd-bench SWIFT_OPTIMIZATION_LEVEL=-O -quiet 2>&1 | grep -v "exit code 0" || true
app=$PWD/build/dd-bench/Build/Products/Debug/Laes.app
osascript -e 'tell application id "app.laes.Laes" to quit' 2>/dev/null || true
while pgrep -xq Laes; do sleep 0.5; done
mkdir -p build/bench
name=build/bench/$(date +%Y%m%d-%H%M%S)
[[ -x $app/Contents/MacOS/Laes ]] || { echo "No bench build at $app" >&2; exit 1; }
# Opened by path and attached to: given an app to launch, xctrace finds it by its id, which can be the installed
# lães. Opened again a moment later, which brings up its window when it starts without one.
open -n $app --args -demo -showWelcome NO -bench $rounds -demoScale $scale -demoNotes $notes -benchSteps $steps
for _ in {1..20}; do pid=$(pgrep -f "^$app/Contents/MacOS/Laes" || true); [[ -n $pid ]] && break; sleep 0.25; done
[[ -n $pid ]] || { echo "The bench build didn't start" >&2; exit 1; }
(sleep 1.5; open $app) &
xcrun xctrace record --template 'Time Profiler' --time-limit 150s --output $name.trace --no-prompt --attach $pid >/dev/null
xcrun xctrace export --input $name.trace --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]' > $name.xml
python3 Scripts/profile.py $name.xml
