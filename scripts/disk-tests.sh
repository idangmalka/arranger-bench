#!/bin/sh
# Mounts throwaway FAT32 / exFAT images inside $1 (never /Volumes) and runs DiskBugs on each.
set -u
W="$1"; cd "$(dirname "$0")/.."; F=0
# Newer tools build a bundle per target, older ones a single bundle.
B=.build/debug/AppTests.xctest; [ -d "$B" ] || B=$(ls -d .build/debug/*PackageTests.xctest | head -1)
for fs in "MS-DOS FAT32:35m" "ExFAT:24m" "APFS:24m"; do
  t="${fs%:*}"; s="${fs#*:}"; i="$W/img.dmg"; m="$W/mnt"; rm -f "$i"; mkdir -p "$m"
  hdiutil create -quiet -size "$s" -fs "$t" -volname BUGTEST "$i" || { echo "no $t image"; F=1; continue; }
  hdiutil attach -quiet -nobrowse -mountpoint "$m" "$i" || { echo "no mount $t"; F=1; continue; }
  echo "=== $t"; df -h "$m" | tail -1
  BUG_VOLUME="$m" perl -e 'alarm 50; exec @ARGV' xcrun xctest -XCTest AppTests.DiskBugs "$B" > "$W/log" 2>&1 || F=1
  grep -qE "Executed [1-9]" "$W/log" || { echo "ran nothing"; F=1; }
  grep -E "error:|TREE|ERROR|Executed|passed" "$W/log" | cut -c1-900
  hdiutil detach -quiet "$m"
done
rm -f "$W/img.dmg" "$W/log"
exit $F
