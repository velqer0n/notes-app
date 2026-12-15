#!/usr/bin/env bash
# Screenshots of typical title states, to look through after a UI change.
#   shots.sh [out_dir]   (default /tmp/notty-shots; old pictures removed)
# Then Read the PNGs and check every screen, not only the changed spot.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
export PATH=/opt/sdk/flutter/bin:$PATH
here=$(dirname "$(readlink -f "$0")")
out=${1:-/tmp/notty-shots}
rm -rf "$out"; mkdir -p "$out"
cp "$here/audit_test.dart" test/zz_audit_test.dart
trap 'rm -f test/zz_audit_test.dart' EXIT
NOTTY_SHOTS="$out" timeout 600 flutter test test/zz_audit_test.dart >"$out/run.log" 2>&1
tail -1 "$out/run.log"
grep -q "All tests passed" "$out/run.log" || { grep -E -A12 "EXCEPTION|Error:" "$out/run.log" | head -40; exit 1; }
ls "$out"/*.png
