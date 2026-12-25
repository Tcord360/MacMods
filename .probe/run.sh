#!/bin/bash
sudo xcode-select -s "$(ls -d /Applications/Xcode*.app | sort -V | tail -1)"
mkdir -p out; clang -fno-objc-arc -framework Cocoa .probe/probe.m -o out/p || exit 1
P=$PWD/out/p
K(){ defaults read -g | grep -i "appleicon"; $P get; }
mkdir -p ~/ProbeFolders/{One,Two,Three}
open ~/ProbeFolders; sleep 3
osascript -e 'tell application "Finder" to set current view of front window to icon view' -e 'tell application "Finder" to set bounds of front window to {500,80,1000,400}'
$P names; K
echo "- keys then save"; defaults write -g AppleIconAppearanceTintColor Other; defaults write -g AppleIconAppearanceCustomTintColor "0.878 0.129 0.541 1.000"; $P save; sleep 3; screencapture -x out/a-keys.png; K
for i in 0 1 2 3 9 10 11; do echo "- set $i"; $P set $i 0.1 0.6 0.2; K; done; sleep 3; screencapture -x out/b-set.png
echo "- keys only"; defaults write -g AppleIconAppearanceTintColor Other; defaults write -g AppleIconAppearanceCustomTintColor "0.45 0.25 0.1 1.000"; sleep 3; screencapture -x out/c-keysonly.png
$P save; sleep 3; screencapture -x out/d-saved.png
echo "- keys removed + save"; defaults delete -g AppleIconAppearanceTintColor; defaults delete -g AppleIconAppearanceCustomTintColor; $P save; sleep 3; screencapture -x out/e-removed.png; K
for f in out/*.png; do sips -Z 1100 -s format jpeg -s formatOptions 60 $f --out /tmp/x.jpg >/dev/null; echo "PIC $(basename $f .png) $(base64 -i /tmp/x.jpg)"; done
exit 0
