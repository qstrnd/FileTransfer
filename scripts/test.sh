#!/bin/zsh
# Runs the Core packages' tests on this Mac, then the unit tests
# (FileTransferTests) on a local iPhone simulator, the same as CI. Usage: scripts/test.sh [simulator name]
# Prints the failing tests and the result; the full log goes to build/test.log.
set -u
cd "$(dirname "$0")/.."

device="${1:-$(xcrun simctl list devices available | grep -m1 -oE 'iPhone [^(]+' | sed 's/ *$//')}"
if [ -z "$device" ]; then
  echo "No iPhone simulator found. Install one in Xcode → Settings → Components." >&2
  exit 1
fi

mkdir -p build
for package in CoreUtilities CoreNetworking; do
  echo "Testing $package"
  if ! swift test --package-path "Packages/$package" > "build/$package.log" 2>&1; then
    grep -E "error:|✘" "build/$package.log" | tail -25
    exit 1
  fi
done
echo "Testing on: $device"
xcodebuild test \
  -project FileTransfer.xcodeproj \
  -scheme FileTransfer \
  -destination "platform=iOS Simulator,name=$device" \
  -derivedDataPath build/DerivedData \
  -only-testing:FileTransferTests \
  CODE_SIGNING_ALLOWED=NO > build/test.log 2>&1
code=$?
grep -E " error:|✘|failed after|TEST (SUCCEEDED|FAILED)" build/test.log | tail -25
exit $code
