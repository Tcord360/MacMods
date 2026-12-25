#!/bin/bash
sudo xcode-select -s "$(ls -d /Applications/Xcode*.app | sort -V | tail -1)"
mkdir -p out; clang -fno-objc-arc -framework Cocoa .probe/probe.m -o out/p || exit 1
P=$PWD/out/p; D=~/ProbeFolders
mkdir -p $D/{One,Two,Three}
show(){ $P icon $D/One; $P icon $D; screencapture -x out/$1.png; }
fopen(){ for i in 1 2 3 4 5 6; do open $D 2>/dev/null && break; sleep 1; done; sleep 2; osascript -e 'tell application "Finder" to set current view of front window to icon view' -e 'tell application "Finder" to set bounds of front window to {500,80,1000,400}'; sleep 1; }
fopen
echo "- before"; show a
echo "- set pink"; $P set 10 0.878 0.129 0.541; sleep 2; show b
echo "- Finder again"; killall Finder; sleep 2; fopen; show c
echo "- Dock, icon services too"; ps ax | grep -i iconserv | grep -v grep; killall Dock iconservicesagent; sudo killall iconservicesd iconservicesagent; killall Finder; sleep 3; fopen; show d
echo "- accent orange, tint automatic"; $P set 0 0 0 0; defaults write -g AppleAccentColor -int 1; $P notify; sleep 2; show e
echo "- red by name"; $P set 2 0 0 0; sleep 2; mkdir $D/New; show f
xattr -w com.apple.metadata:_kMDItemUserTags '("Green\n2")' $D/Two; osascript -e 'tell application "Finder" to set label index of folder "Two" of folder "ProbeFolders" of home to 6'; sleep 2; $P icon $D/Two; show g
system_profiler SPDisplaysDataType | head -20
for f in out/*.png; do sips -Z 1100 -s format jpeg -s formatOptions 60 $f --out /tmp/x.jpg >/dev/null; echo "PIC $(basename $f .png) $(base64 -i /tmp/x.jpg)"; done
exit 0
