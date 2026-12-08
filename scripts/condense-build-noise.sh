#!/bin/bash
# Filter swift build noise on stdin:
#  - drop known-noise ld warnings
#  - collapse SwiftDriver "Command line:" dumps
#  - truncate FixIt(...) blobs
LD_NOISE='ld: warning: search path .*CommandLineTools.*not found'

grep -vE '^\[[0-9][^]]*\]' | \
grep -vE "$LD_NOISE" | awk '
  match($0, /Command line:/) {
    print substr($0, 1, RSTART - 1)
    skip = 1
    next
  }
  skip { if ($0 ~ /^(error|warning):/) skip = 0; else next }
  { print }
' | sed -e 's/: FixIt(.*//'
