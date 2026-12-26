sudo xcode-select -s "$(ls -d /Applications/Xcode*.app | sort -V | tail -1)"
sed -i '' 's/for TEST in .*/for TEST in Modules\/testing\/MacColors_test.swift; do/' Modules/testing/run.sh
./Modules/testing/run.sh; RC=$?
for f in build/testing/out/maccolors-{graphite,buttons,settings,screen}*.png; do sips -Z 1100 -s format jpeg -s formatOptions 80 $f --out /tmp/x.jpg >/dev/null; [[ $f == *graphite* || $f == *buttons* ]] && cp $f /tmp/x.jpg; echo "PIC $(basename $f .png) $(base64 -i /tmp/x.jpg)"; done
exit $RC
