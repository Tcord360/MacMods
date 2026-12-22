#!/bin/bash
# Builds a universal (Apple silicon + Intel) "MacMod's.app", plus a zip and a dmg, into ./build.
# Needs Xcode. The tools themselves are plug-ins built by their own repositories.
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

# Built-in tools: the newest plug-in each app's repository has published ("macmod" release).
# MacMod's can update each one on its own later; a missing one can be installed from Settings.
mkdir -p "$APP/Contents/PlugIns"
while read -r REPO FILE; do
  URL="https://github.com/$REPO/releases/download/macmod"
  if curl -fsSL "$URL/$FILE" -o "build/obj/$FILE"; then
    ditto -x -k "build/obj/$FILE" "$APP/Contents/PlugIns/"
    echo "==> Built in: $REPO $(curl -fsSL "$URL/module.json" || true)"
  else
    echo "::warning::No MacMod's plug-in published yet by $REPO; leaving it out"
  fi
done <<'LIST'
Tcord360/MacMin DockMinimize.macmod.zip
Tcord360/macscr Screenshots.macmod.zip
Tcord360/MacWod DesktopWidgets.macmod.zip
Tcord360/PhotoSync PhotoSync.macmod.zip
Tcord360/MacWifi WifiSwitcher.macmod.zip
Tcord360/MacAwake KeepAwake.macmod.zip
Tcord360/MacAudio AudioSwitcher.macmod.zip
Tcord360/MacCloud CloudDrives.macmod.zip
Tcord360/MacClip ClipboardSync.macmod.zip
LIST

# The tools that live in this repository.
for CONF in Modules/*/module.conf; do
  DIR="$(basename "$(dirname "$CONF")")"
  ./Modules/build_module.sh "$DIR"
  ditto "build/modules/$DIR/$DIR.macmod" "$APP/Contents/PlugIns/$DIR.macmod"
done

echo "==> Icon"
xcrun swift Scripts/make_icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

# Sign with a stable certificate when CI provides one (keeps permissions across updates);
# otherwise ad-hoc, but with a fixed designated requirement (the bundle identifier) instead of
# the default per-build hash, so macOS sees every build as the same app.
# Nested plug-ins are signed one by one first (inside out), then the app without --deep.
sign_all() {  # $1 = identity, rest = extra args for the app itself
  local id="$1"; shift
  for P in "$APP"/Contents/PlugIns/*.macmod; do
    [ -e "$P" ] || continue
    xattr -cr "$P"
    codesign --force --sign "$id" ${SIGN_KEYCHAIN:+--keychain "$SIGN_KEYCHAIN"} "$P" || return 1
  done
  codesign --force --sign "$id" ${SIGN_KEYCHAIN:+--keychain "$SIGN_KEYCHAIN"} "$@" "$APP"
}
for P in "$APP"/Contents/PlugIns/*.macmod; do
  [ -e "$P" ] && { codesign --verify --verbose=4 "$P" 2>&1 || echo "::warning::Downloaded plug-in $(basename "$P") did not verify as-is (re-signing it)"; }
done
if [ -n "${SIGN_IDENTITY:-}" ] && sign_all "$SIGN_IDENTITY"; then
  echo "==> Signed with certificate $SIGN_IDENTITY"
else
  [ -n "${SIGN_IDENTITY:-}" ] && echo "::warning::Certificate signing failed, falling back to ad-hoc"
  sign_all - --requirements '=designated => identifier "com.tcord360.macmods"'
fi
codesign --verify --deep --strict --verbose=2 "$APP"

ditto -c -k --keepParent "$APP" build/MacMods-app.zip

mkdir -p build/dmg
cp -R "$APP" build/dmg/
ln -s /Applications build/dmg/Applications
hdiutil create -volname "MacMod's" -srcfolder build/dmg -ov -format UDZO build/MacMods.dmg

printf '{"version":"1.0.%s","build":%s}\n' "$BUILD" "$BUILD" > build/version.json
echo "==> Done: build/MacMods-app.zip, build/MacMods.dmg, build/version.json"
