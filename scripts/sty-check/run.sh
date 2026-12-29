#!/bin/zsh
# A second opinion on the style writer: run.sh BANKS WORK [ROUNDS]. See README.md.
# plan.py picks the edits from its own reading of the banks, the app writes them, and compare.py reads the results.
# With REPRO=1 the edits are those of repro.jsonl, one for each fault found so far.
set -e
S=${0:A:h}; BANKS=${1:A}; mkdir -p $2; OUT=${2:A}; cd $S/../..
[[ $OUT != $BANKS ]] || { echo 'WORK must not be the folder of banks'; exit 1 }
# Results of an earlier run must not stand in for missing ones.
find $OUT -maxdepth 1 \( -name '*-*.STY' -o -name 'log-*.jsonl' -o -name 'run-*.txt' \) -delete
if [[ -n $REPRO ]] { cp $S/repro.jsonl $OUT/plan.jsonl } else { python3 -IB $S/plan.py $BANKS $OUT/plan.jsonl 2 ${3:-1} }
swift build --build-tests | tail -1
B=.build/debug/BenchCoreTests.xctest; [[ -d $B ]] || B=$(ls -d .build/debug/*PackageTests.xctest | head -1)
for i in {0..7}; do STY_BANKS=$BANKS STY_PLAN=$OUT/plan.jsonl STY_OUT=$OUT STY_SHARD=$i/8 xcrun xctest -XCTest BenchCoreTests.SecondReaderTests $B > $OUT/run-$i.txt 2>&1 & done; wait
python3 -IB $S/compare.py $BANKS $OUT/plan.jsonl $OUT
