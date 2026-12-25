#!/bin/bash
sw_vers
sudo xcode-select -s "$(ls -d /Applications/Xcode*.app | sort -V | tail -1)"
mkdir -p out; clang -fno-objc-arc -framework Cocoa .probe/probe.m -o out/p || exit 1
P=$PWD/out/p
echo "### before"; defaults read -g | grep -i "apple\|NSColor"
echo "### classes"; $P classes
echo "### hardware colours in new processes"
$P colors none
for A in -3 -2 -1 0 1 2 3 4 5 6 7 8 9; do defaults write -g AppleAccentColor -int $A; $P colors "accent $A"; done
defaults delete -g AppleAccentColor
defaults write -g NSColorSimulateHardwareAccent -bool YES
for N in $(seq 1 24); do defaults write -g NSColorSimulatedHardwareEnclosureNumber -int $N; $P colors "hw $N, no accent key"; done
defaults write -g NSColorSimulatedHardwareEnclosureNumber -int 4
for A in -3 -2 4; do defaults write -g AppleAccentColor -int $A; $P colors "hw 4 accent $A"; done
defaults delete -g AppleAccentColor
defaults delete -g NSColorSimulateHardwareAccent; defaults delete -g NSColorSimulatedHardwareEnclosureNumber
echo "### live"
mkdir -p ~/ProbeFolders/{One,Two,Three}
open ~/ProbeFolders; sleep 4
osascript -e 'tell application "Finder" to set current view of front window to icon view' -e 'tell application "Finder" to set bounds of front window to {500,80,1000,400}'
$P watch & W=$!; sleep 3
screencapture -x out/0.png
echo "- highlight teal Other"; defaults write -g AppleHighlightColor "0.2 0.9 0.8 Other"; $P notify; sleep 2; screencapture -x out/1-highlight.png
echo "- accent orange"; defaults write -g AppleAccentColor -int 1; $P notify; sleep 2; screencapture -x out/2-accent.png
echo "- hw 16 with accent removed"; defaults write -g NSColorSimulateHardwareAccent -bool YES; defaults write -g NSColorSimulatedHardwareEnclosureNumber -int 16; defaults delete -g AppleAccentColor; $P notify; sleep 2
$P colors "new process"; screencapture -x out/3-hw.png
echo "- hw 6"; defaults write -g NSColorSimulatedHardwareEnclosureNumber -int 6; $P notify; sleep 2; $P colors "new process"
echo "- folder #E0218A"; defaults write -g AppleIconAppearanceTintColor Other; defaults write -g AppleIconAppearanceCustomTintColor "0.878 0.129 0.541 1.000"; sleep 1; $P save; sleep 4; screencapture -x out/4-folder.png
echo "- folder green"; defaults write -g AppleIconAppearanceCustomTintColor "0.1 0.6 0.2 1.000"; $P save; sleep 4; screencapture -x out/5-folder2.png
defaults read -g | grep -i "appleicon\|NSColor\|AppleAcc\|AppleHigh"
kill $W; killall Finder; sleep 4; open ~/ProbeFolders; sleep 4; screencapture -x out/6-finder-restarted.png
for f in out/*.png; do sips -Z 1100 -s format jpeg -s formatOptions 60 $f --out /tmp/x.jpg >/dev/null; echo "PIC $(basename $f .png) $(base64 -i /tmp/x.jpg)"; done
exit 0
