#!/bin/bash
# probe.sh busy|whole: runs the click tests over and over, each time in a new process, and prints what was lost.
mkdir -p build/probe
kind=$1
only=(-only-testing:SonicTests); times=6
if [[ $kind == busy ]]; then
    only=(-only-testing:SonicTests/WindowTests/PageLinkTests); times=8
    for _ in 1 2 3 4; do yes > /dev/null & done
fi
for ((i = 1; i <= times; i++)); do
    begin=$(date '+%Y-%m-%d %H:%M:%S')
    xcodebuild test-without-building -project Sonic.xcodeproj -scheme Sonic -destination 'platform=macOS' \
        -derivedDataPath build/DerivedData "${only[@]}" -resultBundlePath "build/$i.xcresult" > "build/probe/$i.log" 2>&1
    echo "=== $kind $i: exit $?, failed: $(grep -c "' failed on" "build/probe/$i.log")"
    /usr/bin/log show --style compact --start "$begin" \
        --predicate 'process == "Sonic" AND (category == "probe" OR category == "Gestures" OR category CONTAINS "Hang")' > "build/probe/$i.txt" 2>&1
    echo "opened $(grep -c 'opened ' "build/probe/$i.txt"), lost $(grep -c 'LOST ' "build/probe/$i.txt"), stuck $(grep -c 'Stuck gesture' "build/probe/$i.txt"), left over $(grep 'left over: .' "build/probe/$i.txt" | grep -vc 'left over: $')"
    grep -B9 -A4 -E 'LOST|Stuck gesture' "build/probe/$i.txt" | cut -c1-420
done
kill $(jobs -p) 2>/dev/null
exit 0
