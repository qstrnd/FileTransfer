#!/bin/zsh
# Runs the screen snapshot tests (ScreenSnapshotTests) on the pinned simulator
# they were recorded on: "FileTransfer Snapshots", an iPhone 17 Pro on iOS 27.3.
# Creates that simulator if it's missing.
#
#   scripts/snapshots.sh            compare against the reference images
#   scripts/snapshots.sh --record   re-record every reference image
#
# Reference images live in FileTransferTests/Snapshots/__Snapshots__. Failed
# comparisons leave the new image and a diff in the test log (build/snapshots.log).
set -u
cd "$(dirname "$0")/.."

name="FileTransfer Snapshots"
devicetype="com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"
runtime="com.apple.CoreSimulator.SimRuntime.iOS-27-3"

if ! xcrun simctl list runtimes | grep -q "$runtime"; then
  echo "The iOS 27.3 simulator runtime is missing. Install it in Xcode → Settings → Components." >&2
  exit 1
fi
udid=$(xcrun simctl list devices | grep "$name (" | grep -oE '[0-9A-F-]{36}' | head -1)
if [ -z "$udid" ]; then
  udid=$(xcrun simctl create "$name" "$devicetype" "$runtime")
  echo "Created simulator $name ($udid)"
fi

record=""
[ "${1:-}" = "--record" ] && record="all"

mkdir -p build
echo "Snapshots on: $name ($udid)${record:+, recording}"
TEST_RUNNER_SNAPSHOT_RECORD="$record" xcodebuild test \
  -project FileTransfer.xcodeproj \
  -scheme FileTransfer \
  -destination "id=$udid" \
  -derivedDataPath build/DerivedData \
  -parallel-testing-enabled NO \
  -only-testing:FileTransferTests/ScreenSnapshotTests \
  CODE_SIGNING_ALLOWED=NO > build/snapshots.log 2>&1
code=$?
# A skipped suite still says TEST SUCCEEDED. Skipping means the simulator
# isn't the pinned one (wrong name or iOS version), so nothing was compared.
if grep -q "Test case 'ScreenSnapshotTests/.*' skipped" build/snapshots.log; then
  echo "error: the snapshot tests were skipped: \"$name\" must run iOS 27.3 (see SnapshotDevice in ScreenSnapshotTests.swift)." >&2
  exit 1
fi
grep -E " error:|✘|failed after|recorded|TEST (SUCCEEDED|FAILED)" build/snapshots.log | tail -40
exit $code
