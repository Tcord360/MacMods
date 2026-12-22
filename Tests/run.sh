#!/bin/bash
# Tests the app that build.sh just built, with its real plug-ins, on GitHub's Mac runner. It moves
# the pointer. The test runs as a separate app with its own settings.
# Pictures and logs go to build/testing/out.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/build/testing/out"
APP="build/testing/MacModsTest.app"
rm -rf build/testing
mkdir -p "$OUT" build/testing/src

cp Tests/Dropdown_test.swift build/testing/src/main.swift   # top-level code has to be in main.swift
SOURCES=()
while IFS= read -r -d '' f; do SOURCES+=("$f"); done < <(find Sources -name '*.swift' ! -name main.swift -print0 | sort -z)

ditto "build/MacMod's.app" "$APP"
xcrun -sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -module-name MacModsTest \
  "${SOURCES[@]}" Modules/testing/TestSupport.swift build/testing/src/main.swift -o "$APP/Contents/MacOS/MacMods"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.tcord360.macmods.test" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
defaults delete com.tcord360.macmods.test 2>/dev/null || true

"$APP/Contents/MacOS/MacMods" "$OUT" 2>&1 | tee "$OUT/Dropdown.log"
