#!/bin/bash
# Runs the probe in its variants; each one's lines come out of the result bundle as an attachment.
mkdir -p build/probe
run() { # run <name> [VAR=value ...]
    local name=$1; shift
    env "$@" xcodebuild test-without-building -project Sonic.xcodeproj -scheme Sonic -destination 'platform=macOS' \
        -derivedDataPath build/DerivedData -only-testing:'SonicTests/WindowTests/ProbeTests' \
        -resultBundlePath "build/$name.xcresult" > "build/probe/$name.log" 2>&1
    echo "=== $name: exit $?"
    xcrun xcresulttool export attachments --path "build/$name.xcresult" --output-path "build/probe/$name" > /dev/null
    find "build/probe/$name" -name '*.txt' -exec cat {} +
    grep -c "Stuck gesture" "build/probe/$name.log"
}
run sent TEST_RUNNER_PROBE_ROUNDS=8
run posted TEST_RUNNER_PROBE_ROUNDS=8 TEST_RUNNER_PROBE_POST=1
for _ in 1 2 3; do yes > /dev/null & done
run sent-busy TEST_RUNNER_PROBE_ROUNDS=8
run posted-busy TEST_RUNNER_PROBE_ROUNDS=8 TEST_RUNNER_PROBE_POST=1
kill $(jobs -p)
exit 0
