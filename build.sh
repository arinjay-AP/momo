#!/bin/bash
# Tests, builds and opens Momo. Run it again after any change to the code.
set -euo pipefail
cd "$(dirname "$0")"

if [ "$(uname)" != "Darwin" ]; then echo "Momo only builds on a Mac."; exit 1; fi
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Apple's Command Line Tools are missing. Run: xcode-select --install"
  exit 1
fi

mkdir -p build
echo "1/3 Testing the safety rules"
xcrun swiftc -swift-version 5 Sources/AppMatcher.swift Sources/Chord.swift Sources/Keys.swift Sources/Safety.swift Sources/WakeWord.swift Sources/Shortcuts.swift Sources/Dictation.swift Sources/Memory.swift Sources/Reminders.swift Tests/main.swift -o build/tests
./build/tests

echo "2/3 Building Momo"
rm -rf build/Momo.app
mkdir -p build/Momo.app/Contents/MacOS
cp Info.plist build/Momo.app/Contents/Info.plist
xcrun swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos26.0" Sources/*.swift -o build/Momo.app/Contents/MacOS/Momo
xattr -cr build/Momo.app
signing="$HOME/Library/Application Support/Momo/signing"
if [ -f "$signing/identity" ]; then
  # The same key every time, so macOS keeps your permissions after an update.
  security unlock-keychain -p "$(cat "$signing/password")" "$signing/momo.keychain-db"
  codesign --force --keychain "$signing/momo.keychain-db" --sign "$(cat "$signing/identity")" build/Momo.app
else
  echo "No signing key, so macOS will ask for permissions again. Run make-key.sh once to avoid that."
  codesign --force --sign - build/Momo.app
fi

if [ "${1:-}" = "--no-open" ]; then echo "Built, not opened."; exit 0; fi

echo "3/3 Opening Momo"
pkill -x Momo || true
# Wait until it has quit, or the old copy can put its old permission back.
for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Momo >/dev/null || break; sleep 0.5; done
sleep 1
# It lives in your own Applications folder, so Open at Login always finds it.
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/Momo.app"
mv build/Momo.app "$HOME/Applications/"
open "$HOME/Applications/Momo.app"
echo "Done. Look for the waveform icon in the menu bar."
echo "This script never changes your permissions. If macOS stops trusting the new build, remove Momo from the"
echo "Accessibility list with the minus button and add it again."
