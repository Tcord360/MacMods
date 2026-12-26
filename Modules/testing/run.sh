#!/bin/bash
# Tests the plug-ins on a Mac with real key presses, windows and files. For GitHub's Mac runners,
# where programs may use Accessibility: it moves the pointer and closes Finder windows.
# Pictures and logs go to build/testing/out. Give tool folders (run.sh MenuBarHider) to test only those.
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="$PWD/build/testing/out"
rm -rf build/testing
mkdir -p "$OUT"

FAILED=0
for TEST in Modules/testing/*_test.swift; do
  DIR="$(basename "$TEST" _test.swift)"
  [ $# -eq 0 ] || [[ " $* " == *" $DIR "* ]] || continue
  echo "==> Testing $DIR"
  mkdir -p "build/testing/$DIR"
  cp "$TEST" "build/testing/$DIR/main.swift"   # top-level code has to be in main.swift
  xcrun -sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -module-name "${DIR}Test" \
    Modules/"$DIR"/*.swift Modules/Shared/*.swift Sources/Shared/PluginInterface.swift \
    Modules/testing/TestSupport.swift "build/testing/$DIR/main.swift" -o "build/testing/$DIR/test" || { FAILED=1; continue; }
  "build/testing/$DIR/test" "$OUT" 2>&1 | tee "$OUT/$DIR.log" || FAILED=1
done
exit $FAILED
