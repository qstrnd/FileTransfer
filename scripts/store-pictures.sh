#!/bin/zsh
# Makes the App Store pictures: a caption (scripts/store-pictures/captions.json)
# above a screenshot of a scenario, for iPhone, iPad and Mac.
# Output: fastlane/store/<ios|osx>/<language>/. Not committed (see .gitignore).
#
#   scripts/store-pictures.sh                 every language
#   scripts/store-pictures.sh en-US ar-SA     only these
#
# Upload them with `fastlane ios listing screenshots:true`.
set -u
cd "$(dirname "$0")/.."
repo=$PWD raw=$PWD/build/store-raw
mkdir -p $raw
languages=("$@")
[ $# -eq 0 ] && languages=(en-US de-DE es-ES fr-FR it pt-BR ru ja ko zh-Hans ar-SA)
mobile=(connected receivedPhotos sending browserAccess folder sharedItems)
desktop=(connected sending folder sharedItems)

build() { # name, destination, extra settings
  local name=$1 destination=$2; shift 2
  xcodebuild build -project FileTransfer.xcodeproj -scheme FileTransfer -configuration Debug \
    -derivedDataPath build/$name -destination "$destination" -skipMacroValidation "$@" > build/$name.log 2>&1 \
    || { echo "Build failed, see build/$name.log" >&2; exit 1; }
}
simulator() { # name, device type: finds it or makes it
  local id=$(xcrun simctl list devices available | grep -F "$1 (" | head -1 | grep -oE '[0-9A-F-]{36}')
  [ -n "$id" ] || id=$(xcrun simctl create "$1" "$2")
  xcrun simctl bootstatus $id -b >/dev/null 2>&1
  xcrun simctl status_bar $id override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --operatorName '' --batteryState charged --batteryLevel 100
  echo $id
}
shoot() { # kind, simulator
  local kind=$1 id=$2 ready=$raw/$1.ready
  xcrun simctl install $id build/dd-store-sim/Build/Products/Debug-iphonesimulator/FileTransfer.app
  for language in $languages; do for scenario in $mobile; do
    rm -f $ready
    xcrun simctl launch --terminate-running-process $id com.qstrnd.FileTransfer -FTScenario $scenario \
      -AppleLanguages "($language)" -AppleLocale ${language//-/_} -FTTellSettled $ready >/dev/null
    for i in {1..120}; do [ -f $ready ] && break; sleep 0.25; done
    [ -f $ready ] || echo "$kind $scenario $language never got ready" >&2
    xcrun simctl io $id screenshot $raw/$kind-$scenario.$language.png >/dev/null 2>&1
  done; done
}
shootMac() {
  local app=build/dd-store-mac/Build/Products/Debug-maccatalyst/FileTransfer.app/Contents/MacOS/FileTransfer
  for language in $languages; do for scenario in $desktop; do
    local mirrored=()
    [[ $language == ar* ]] && mirrored=(-AppleTextDirection YES -NSForceRightToLeftWritingDirection YES)
    $app -FTScenario $scenario $mirrored -AppleLanguages "($language)" -AppleLocale ${language//-/_} \
      -FTSaveWindow $raw/mac-$scenario.$language.png >/dev/null 2>&1
  done; done
}

phone=$(simulator "FileTransfer Store iPhone" "iPhone 17 Pro Max")
pad=$(simulator "FileTransfer Store iPad" "iPad Pro 13-inch (M5)")
build dd-store-sim "id=$phone" CODE_SIGN_IDENTITY=-
build dd-store-mac "platform=macOS,variant=Mac Catalyst" CODE_SIGNING_ALLOWED=NO
shoot phone $phone & shoot pad $pad & shootMac & wait
xcrun simctl shutdown $phone; xcrun simctl shutdown $pad
swiftc -O scripts/store-pictures/frame.swift -o build/store-frame && python3 scripts/store-pictures/compose.py build/store-frame $raw $languages
