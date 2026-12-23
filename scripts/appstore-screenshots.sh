#!/bin/zsh
# Takes the App Store screenshots with fastlane snapshot (see fastlane/Snapfile):
# every app language on iPhone 17 Pro Max and iPad Pro 13-inch.
# Output: fastlane/screenshots/<language>/. Not committed (see .gitignore).
#
#   scripts/appstore-screenshots.sh                 every language
#   scripts/appstore-screenshots.sh en-US ar-SA     only these
#
# fastlane runs under the system Ruby: Homebrew's Ruby can't load its gems here.
set -u
cd "$(dirname "$0")/.."
if ! command -v fastlane >/dev/null; then
  echo "fastlane isn't installed: brew install fastlane (or gem install fastlane)." >&2
  exit 1
fi
export LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8
args=()
[ $# -gt 0 ] && args=("languages:${(j:,:)@}")
exec /usr/bin/ruby "$(command -v fastlane)" ios screenshots "${args[@]}"
