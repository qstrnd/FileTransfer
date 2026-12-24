#!/bin/zsh
# Runs the screen snapshot tests on the pinned simulators they were recorded
# on, both on iOS 27.3, creating them if they're missing:
#   - "FileTransfer Snapshots" (iPhone 17 Pro): ScreenSnapshotTests, every
#     scenario rendered in the test host, light and dark; then
#     LandscapeSnapshotTests (every iPhone size in landscape) and
#     HistorySnapshotTests (every kind of history row).
#   - "FileTransfer Snapshots Duo" (iPhone Duo): DuoSnapshotTests, every
#     scenario closed, half open and open. A UI test, because only UI tests
#     can move the hinge; the status bar is pinned to 9:41 for it.
#
#   scripts/snapshots.sh            compare against the reference images
#   scripts/snapshots.sh --record   re-record every reference image
#   scripts/snapshots.sh --record-changed   re-record only those that differ
#
# References: FileTransferTests/Snapshots/__Snapshots__ and
# FileTransferUITests/__Snapshots__. Logs: build/snapshots*.log; failed
# comparisons are attached to the result bundle in build/DerivedData/Logs/Test.
set -u
cd "$(dirname "$0")/.."

runtime="com.apple.CoreSimulator.SimRuntime.iOS-27-3"
if ! xcrun simctl list runtimes | grep -q "$runtime"; then
  echo "The iOS 27.3 simulator runtime is missing. Install it in Xcode → Settings → Components." >&2
  exit 1
fi

record=""
[ "${1:-}" = "--record" ] && record="all"
[ "${1:-}" = "--record-changed" ] && record="failed"
mkdir -p build

# The pinned simulator's id, created on first use.
simulator() {
  local name=$1 devicetype=$2 udid
  udid=$(xcrun simctl list devices | grep "$name (" | grep -oE '[0-9A-F-]{36}' | head -1)
  if [ -z "$udid" ]; then
    udid=$(xcrun simctl create "$name" "$devicetype" "$runtime")
    echo "Created simulator $name ($udid)" >&2
  fi
  echo "$udid"
}

# run <simulator name> <udid> <test identifier> <suite name> <log>
run() {
  local name=$1 udid=$2 only=$3 suite=$4 log=$5 code
  echo "$suite on: $name ($udid)${record:+, recording}"
  TEST_RUNNER_SNAPSHOT_RECORD="$record" xcodebuild test \
    -project FileTransfer.xcodeproj \
    -scheme FileTransfer \
    -destination "id=$udid" \
    -derivedDataPath build/DerivedData \
    -parallel-testing-enabled NO \
    -only-testing:"$only" \
    CODE_SIGNING_ALLOWED=NO > "$log" 2>&1
  code=$?
  # A skipped suite still says TEST SUCCEEDED. Skipping means the simulator
  # isn't the pinned one (wrong name or iOS version), so nothing was compared.
  if grep -qE "Test case '$suite/.*' skipped|Test Case '-\[FileTransferUITests\.$suite .*\]' skipped" "$log"; then
    echo "error: $suite was skipped: \"$name\" must run iOS 27.3." >&2
    return 1
  fi
  grep -E " error:|✘|failed after|recorded|XCTAssert|TEST (SUCCEEDED|FAILED)" "$log" | tail -40
  return $code
}

phone=$(simulator "FileTransfer Snapshots" "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro")
duo=$(simulator "FileTransfer Snapshots Duo" "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo")

run "FileTransfer Snapshots" "$phone" FileTransferTests/ScreenSnapshotTests \
  ScreenSnapshotTests build/snapshots.log
phone_code=$?
run "FileTransfer Snapshots" "$phone" FileTransferTests/LandscapeSnapshotTests \
  LandscapeSnapshotTests build/snapshots-landscape.log || phone_code=1
run "FileTransfer Snapshots" "$phone" FileTransferTests/HistorySnapshotTests \
  HistorySnapshotTests build/snapshots-history.log || phone_code=1

# The Duo tests capture the real screen, status bar included.
xcrun simctl boot "$duo" 2>/dev/null
xcrun simctl status_bar "$duo" override --time 9:41 --dataNetwork wifi --wifiMode active \
  --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
run "FileTransfer Snapshots Duo" "$duo" FileTransferUITests/DuoSnapshotTests \
  DuoSnapshotTests build/snapshots-duo.log
duo_code=$?
xcrun simctl status_bar "$duo" clear

[ $phone_code -eq 0 ] && [ $duo_code -eq 0 ]
