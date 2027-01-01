#!/bin/bash
# The tests of integration_test on the emulator, all or the one in ONLY.
: > all.txt
while read -r name out; do
  if [ -n "$ONLY" ] && [ "$ONLY" != "$name" ]; then continue; fi
  flutter test "integration_test/${name}_test.dart" -d emulator-5554 \
    --reporter expanded > "$out" 2>&1 < /dev/null || touch failed
  cat "$out" >> all.txt
done <<'LIST'
video phone.txt
figure figure.txt
voice voice.txt
translate translate.txt
page_text pages.txt
save_date dates.txt
avif avif.txt
web_files webfiles.txt
LIST
cat all.txt
