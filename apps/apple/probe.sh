#!/bin/bash
# probe.sh: the probe with events sent to the window, and with events that go through the app's queue.
mkdir -p build/probe
/usr/libexec/PlistBuddy -c 'Print :NSViewGestureRecognizerIsExclusive' build/DerivedData/Build/Products/Debug/Sonic.app/Contents/Info.plist
for mode in sent posted; do
    begin=$(date '+%Y-%m-%d %H:%M:%S')
    [[ $mode == posted ]] && export TEST_RUNNER_PROBE_POST=1
    xcodebuild test-without-building -project Sonic.xcodeproj -scheme Sonic -destination 'platform=macOS' \
        -derivedDataPath build/DerivedData -only-testing:SonicTests/WindowTests/ProbeTests > "build/probe/$mode.log" 2>&1
    echo "=== $1 $mode: exit $?"
    /usr/bin/log show --style compact --start "$begin" \
        --predicate 'process == "Sonic" AND (category == "probe" OR category == "Gestures")' > "build/probe/$mode.txt" 2>&1
    grep -E 'opened|LOST|Stuck|state = ' "build/probe/$mode.txt" | sed -E 's/^.*probe\] //; s/^.*(state = [A-Za-z]*).*(0x[0-9a-f]*)>; target.*/      \1 view \2/' | cut -c1-260
done
exit 0
