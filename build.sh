#!/bin/bash
# Builds a universal (Apple silicon + Intel) "MacMod's.app", plus a zip and a dmg, into ./build.
# Needs Xcode 26 (for the macOS 26 Liquid Glass used by Desktop Widgets).
set -euo pipefail
cd "$(dirname "$0")"

APP="build/MacMod's.app"
BUILD="${BUILD_NUMBER:-0}"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj

SOURCES=()
while IFS= read -r -d '' f; do SOURCES+=("$f"); done < <(find Sources -name '*.swift' -print0 | sort -z)

for ARCH in arm64 x86_64; do
  echo "==> Compiling $ARCH"
  xcrun -sdk macosx swiftc -O -swift-version 5 \
    -target "$ARCH-apple-macos14.0" \
    -module-name MacMods \
    "${SOURCES[@]}" \
    -o "build/obj/MacMods-$ARCH"
done
lipo -create build/obj/MacMods-arm64 build/obj/MacMods-x86_64 -output "$APP/Contents/MacOS/MacMods"

cp Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 1.0.$BUILD" "$APP/Contents/Info.plist"
echo "==> Version 1.0.$BUILD (build $BUILD)"

cp Resources/photosync-sleephelper.sh "$APP/Contents/Resources/"

echo "==> Icon"
xcrun swift Scripts/make_icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

# Sign with a stable certificate when CI provides one (keeps permissions across updates);
# otherwise ad-hoc, but with a fixed designated requirement (the bundle identifier) instead of
# the default per-build hash, so macOS sees every build as the same app.
if [ -n "${SIGN_IDENTITY:-}" ] && codesign --force --deep --sign "$SIGN_IDENTITY" ${SIGN_KEYCHAIN:+--keychain "$SIGN_KEYCHAIN"} "$APP"; then
  echo "==> Signed with certificate $SIGN_IDENTITY"
else
  [ -n "${SIGN_IDENTITY:-}" ] && echo "::warning::Certificate signing failed, falling back to ad-hoc"
  codesign --force --deep --sign - --requirements '=designated => identifier "com.tcord360.macmods"' "$APP"
fi
codesign --verify --verbose "$APP"

ditto -c -k --keepParent "$APP" build/MacMods-app.zip

mkdir -p build/dmg
cp -R "$APP" build/dmg/
ln -s /Applications build/dmg/Applications
hdiutil create -volname "MacMod's" -srcfolder build/dmg -ov -format UDZO build/MacMods.dmg

printf '{"version":"1.0.%s","build":%s}\n' "$BUILD" "$BUILD" > build/version.json
echo "==> Done: build/MacMods-app.zip, build/MacMods.dmg, build/version.json"
