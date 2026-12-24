#!/usr/bin/env bash
# Presses every button of the app and lists what broke.
#   crawl.sh [out_dir] [only]   CRAWL_BIG=1 — narrow screen, large letters
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
export PATH=/opt/sdk/flutter/bin:$PATH
here=$(dirname "$(readlink -f "$0")")
out=${1:-/tmp/notty-crawl}; n=${CRAWL_SHARDS:-3}
rm -rf "$out"; mkdir -p "$out"
cp "$here/crawl_test.dart" test/zz_crawl_test.dart
trap 'rm -f test/zz_crawl_test.dart' EXIT
for ((i = 0; i < n; i++)); do
  CRAWL_ONLY=${2:-} CRAWL_SHARD=$i CRAWL_SHARDS=$n NOTTY_CRAWL="$out/$i.txt" \
    flutter test test/zz_crawl_test.dart >"$out/run$i.log" 2>&1 &
  sleep 4
done
wait
grep -h -A8 '^!!' "$out"/*.txt; tail -qn1 "$out"/*.txt
