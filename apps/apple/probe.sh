#!/bin/bash
# probe.sh <loops>: the real click tests, over and over in new processes, beside that many busy loops.
mkdir -p build/probe
for ((n = 0; n < $1; n++)); do yes > /dev/null & done
begin=$(date '+%Y-%m-%d %H:%M:%S'); end=$((SECONDS + 780)); bad=0
for ((i = 1; SECONDS < end; i++)); do
    log=build/probe/$i.log
    xcodebuild test-without-building -project Sonic.xcodeproj -scheme Sonic -destination 'platform=macOS' -derivedDataPath build/DerivedData \
        -only-testing:SonicTests/WindowTests/PageLinkTests -only-testing:SonicTests/WindowTests/PlayerBarTests > "$log" 2>&1
    code=$?; ((code == 0)) || ((bad++))
    echo "=== $1 loops, run $i: exit $code, passed $(grep -c "' passed on" "$log"), failed $(grep -c "' failed on" "$log")"
    grep "' failed on" "$log"
done
kill $(jobs -p)
/usr/bin/log show --style compact --start "$begin" --predicate 'process == "Sonic" AND category == "Gestures"' > build/probe/gestures.txt 2>&1
echo "=== $1 loops: $((i - 1)) runs, $bad failed, stuck gestures $(grep -c 'Stuck gesture' build/probe/gestures.txt)"
((bad == 0))
