#!/bin/bash
# The tests of integration_test on the emulator, all or the one in ONLY.
: > all.txt
while read -r name out; do
  if [ -n "$ONLY" ] && [ "$ONLY" != "$name" ]; then continue; fi
  # Google's own services restart on a fresh phone and take the app with them:
  # once more when it was killed and not when it failed.
  for try in 1 2 3; do
    flutter test "integration_test/${name}_test.dart" -d emulator-5554 \
      --reporter expanded > "$out" 2>&1 < /dev/null && break
    if [ $try = 3 ] || ! grep -q "did not complete" "$out"; then touch failed; break; fi
    sleep 20
  done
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
hear hear.txt
LIST
cat all.txt
