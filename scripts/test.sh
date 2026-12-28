#!/bin/sh
# Runs the test groups side by side. A hung audio device cannot block it for long.
set -eu
cd "$(dirname "$0")/.."
if ! OUT=$(swift build --build-tests 2>&1); then echo "$OUT" | grep -E 'error:' | sort -u; exit 1; fi
B=$(ls -d .build/debug/*.xctest | head -1)
L=$(mktemp -d); F=0
for c in $(sed -nE 's/^final class ([A-Za-z]+Tests).*/\1/p' Tests/BenchCoreTests/*.swift); do
  ( perl -e 'alarm 90; exec @ARGV' xcrun xctest -XCTest "BenchCoreTests.$c" "$B" > "$L/$c" 2>&1 || touch "$L/failed"
    echo "$c: $(grep -m1 -oE 'Executed [0-9]+ tests?, with [0-9]+ failures?' "$L/$c" || echo 'did not finish')"
    grep -E 'error:' "$L/$c" | head -20 || true ) &
done
wait
[ ! -e "$L/failed" ]
