#!/usr/bin/env bash
# One command before every commit.
#   check.sh              format + analyze + tests of what changed (vs HEAD)
#   check.sh test/x.dart  format + analyze + these tests
#   check.sh --full       format + analyze + the whole suite (~6–7 min)
# Exit code is non-zero on any problem; the last lines say what failed.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
export PATH=/opt/sdk/flutter/bin:$PATH
log=$(mktemp "${TMPDIR:-/tmp}/notty-check.XXXXXX.log")

dart format lib test >/dev/null || { echo "FORMAT FAILED"; exit 1; }

issues=$(timeout 200 flutter analyze 2>&1 | grep -E "(error|warning|info) •")
if [ -n "$issues" ]; then echo "$issues"; echo "ANALYZE: problems above"; exit 1; fi
echo "analyze: clean"

if [ "${1:-}" = "--full" ]; then
  tests=()
elif [ $# -gt 0 ]; then
  tests=("$@")
else
  # Tests that changed, plus tests that mention a changed lib file's name.
  mapfile -t changed < <(git status --porcelain | awk '{print $2}' | grep -E '\.dart$')
  declare -A pick=()
  for f in "${changed[@]}"; do
    case "$f" in
      test/*_test.dart) [ -f "$f" ] && pick[$f]=1 ;;
      lib/*)
        base=$(basename "$f" .dart)
        for t in $(grep -l "$base" test/*_test.dart 2>/dev/null); do pick[$t]=1; done ;;
    esac
  done
  tests=("${!pick[@]}")
  if [ ${#tests[@]} -eq 0 ]; then echo "no related tests found: run with --full"; exit 0; fi
  echo "tests: ${tests[*]}"
fi

timeout 900 flutter test "${tests[@]}" >"$log" 2>&1
tail -1 "$log"
if ! grep -q "All tests passed" "$log"; then
  grep -E "\[E\]$" "$log" | sed 's/^[0-9:]* [+0-9 -]*: //' | sort -u
  echo "TESTS FAILED — details: $log"
  exit 1
fi
