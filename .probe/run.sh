sudo xcode-select -s "$(ls -d /Applications/Xcode*.app | sort -V | tail -1)"
sed -i '' 's/for TEST in .*/for TEST in Modules\/testing\/MacColors_test.swift; do/' Modules/testing/run.sh
./Modules/testing/run.sh; RC=$?
if [ "$1" = app ]; then ./build.sh > /tmp/b.txt 2>&1 || { tail -40 /tmp/b.txt; RC=1; }
mv build/testing/out /tmp/o; sed -i '' 's/for TEST in .*/for TEST in SelectionColor; do/' Tests/run.sh; ./Tests/run.sh || RC=1; cp /tmp/o/* build/testing/out/; fi
for f in build/testing/out/*.png; do sips -Z 1100 -s format jpeg -s formatOptions 70 $f --out /tmp/x.jpg >/dev/null; echo "PIC $(basename $f .png) $(base64 -i /tmp/x.jpg)"; done
exit $RC

