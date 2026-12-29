#!/bin/sh
# Runs the test groups side by side. A hung audio device cannot block it for more than 5 minutes; a busy Mac needs about 2.
set -eu
cd "$(dirname "$0")/.."
if ! OUT=$(swift build --build-tests 2>&1); then echo "$OUT" | grep -E 'error:' | sort -u; exit 1; fi
L=$(mktemp -d); F=0
for t in BenchCoreTests AppTests; do
# Newer tools build a bundle per target, older ones a single bundle.
B=.build/debug/$t.xctest; [ -d "$B" ] || B=$(ls -d .build/debug/*PackageTests.xctest | head -1)
for c in $(sed -nE 's/^(@MainActor )?final class ([A-Za-z]+Tests).*/\2/p' Tests/$t/*.swift); do
  ( perl -e 'alarm 300; exec @ARGV' xcrun xctest -XCTest "$t.$c" "$B" > "$L/$c" 2>&1 || touch "$L/failed"
    echo "$c: $(grep -m1 -oE 'Executed [0-9]+ tests?, with .*[0-9]+ failures?' "$L/$c" || echo 'did not finish')"
    # A group that ran nothing has not passed.
    grep -qE 'Executed [1-9]' "$L/$c" || touch "$L/failed"
    grep -E 'error:' "$L/$c" | head -20 || true ) &
done
done
wait
[ ! -e "$L/failed" ]
