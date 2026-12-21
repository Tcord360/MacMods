#!/bin/bash
# Builds one of the plug-ins that live in this repository: Modules/build_module.sh FinderCut
# Writes build/modules/<Name>/<Name>.macmod, a zip of it and module.json (what the update button
# compares). Needs Xcode.
#
# A plug-in's build number is the number of commits that touched its folder (or Modules/Shared),
# so it only goes up when that plug-in changed, and the copy built into MacMod's and the one in
# the plug-in's own release carry the same number. That needs the full git history.
set -euo pipefail
cd "$(dirname "$0")/.."

DIR="Modules/$1"
source "$DIR/module.conf"         # NAME, TITLE, TOOL_ID, MODULE, PRINCIPAL
MIN_OS="14.0"
BUILD="$(git rev-list --count HEAD -- "$DIR" Modules/Shared 2>/dev/null || echo 0)"
INTERFACE="Sources/Shared/PluginInterface.swift"
API=$(sed -nE 's/.*static let version = ([0-9]+).*/\1/p' "$INTERFACE" | head -1)

OUT="build/modules/$NAME"
BUNDLE="$OUT/$NAME.macmod"
rm -rf "$OUT"
mkdir -p "$BUNDLE/Contents/MacOS" "$OUT/obj"

for ARCH in arm64 x86_64; do
  echo "==> Compiling $NAME plug-in ($ARCH)"
  xcrun -sdk macosx swiftc -O -swift-version 5 \
    -target "$ARCH-apple-macos$MIN_OS" \
    -module-name "$MODULE" -emit-library \
    "$DIR"/*.swift Modules/Shared/*.swift "$INTERFACE" \
    -o "$OUT/obj/$MODULE-$ARCH"
done
lipo -create "$OUT/obj/$MODULE-arm64" "$OUT/obj/$MODULE-x86_64" -output "$BUNDLE/Contents/MacOS/$MODULE"

cat > "$BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleIdentifier</key><string>com.tcord360.macmods.$TOOL_ID</string>
    <key>CFBundleExecutable</key><string>$MODULE</string>
    <key>CFBundlePackageType</key><string>BNDL</string>
    <key>CFBundleShortVersionString</key><string>1.0.$BUILD</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>NSPrincipalClass</key><string>$PRINCIPAL</string>
    <key>MacModToolID</key><string>$TOOL_ID</string>
    <key>MacModAPIVersion</key><integer>$API</integer>
</dict>
</plist>
PLIST

codesign --force --sign - "$BUNDLE"
codesign --verify --verbose "$BUNDLE"
(cd "$OUT" && ditto -c -k --keepParent "$NAME.macmod" "$NAME.macmod.zip")
printf '{"id":"%s","name":"%s","version":"1.0.%s","build":%s,"api":%s,"file":"%s.macmod.zip"}\n' \
  "$TOOL_ID" "$TITLE" "$BUILD" "$BUILD" "$API" "$NAME" > "$OUT/module.json"
cat "$OUT/module.json"
