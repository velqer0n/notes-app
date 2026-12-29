#!/bin/bash
# Closes Notty in every way a phone does and opens it again; each time the
# screen is kept and must not be empty. Called by .github/workflows/again.yml.
A=app.notty.notty
mkdir -p again; bad=0
open() { adb shell am start -W -n $A/.MainActivity -a android.intent.action.MAIN -c android.intent.category.LAUNCHER > /dev/null; }
task() { adb shell am stack list | grep -o "taskId=[0-9]*: $A" | grep -o "[0-9]*" | head -1; }
look() {
  sleep "${2:-8}"
  adb exec-out screencap -p > "again/$1.png"
  n=$(convert "again/$1.png" -gravity center -crop 90%x80%+0+0 +repage -format %k info:)
  echo "$1: colours $n, pid $(adb shell pidof $A)" | tee -a again/result.txt
  if [ "${n:-0}" -lt 20 ]; then echo "$1: EMPTY" | tee -a again/result.txt; bad=1; fi
}
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell pm grant $A android.permission.POST_NOTIFICATIONS
adb shell appops set $A REQUEST_INSTALL_PACKAGES allow
adb logcat -c
open; look 1_first 40
adb shell input keyevent BACK; sleep 3; open; look 2_back
adb shell input keyevent HOME; sleep 3; open; look 3_home
for w in 0 0.3 0.7 1 2 4 12; do adb shell am stack remove "$(task)"; sleep $w; open; look "4_swiped_$w" 12; done
adb shell settings put global always_finish_activities 1
for w in 0 1 5; do adb shell input keyevent HOME; sleep $w; open; look "5_dropped_$w" 12; done
adb shell settings put global always_finish_activities 0
# A media button or the shade wakes the service with no screen.
adb shell am stack remove "$(task)"; sleep 6
adb shell am startservice -n $A/com.ryanheise.audioservice.AudioService; sleep 6
open; look 6_service 12
# A start that hangs ends by itself.
adb shell run-as $A touch app_flutter/stuck
adb shell am force-stop $A; open; look 7_stuck 45
# The activity is made anew over the same engine: the installer opens all
# the same.
adb shell run-as $A touch app_flutter/open_apk
adb shell am stack remove "$(task)"; open; sleep 12
adb exec-out screencap -p > again/8_installer.png
adb shell dumpsys activity activities | grep -m1 -i "ResumedActivity" | tee -a again/result.txt
adb shell dumpsys activity activities | grep -m1 -i "ResumedActivity" | grep -qi installer || { echo "installer: NOT OPEN" | tee -a again/result.txt; bad=1; }
# A text chosen in another app: translated by the phone, over that app.
mkdir -p light
base=$(grep -m1 "_mozilla =" -A2 lib/services/light_translator.dart | grep -o "'[^']*'" | tr -d "'\n")
for k in vocab model lex; do
  u=$(grep -A1 "'en-ru\.$k\.zst'" lib/services/light_translator.dart | grep -o "/[^']*zst" | tail -1)
  curl -sSfL "$base$u" | zstd -dq -o "light/en-ru.$k" -f
  adb push "light/en-ru.$k" "/data/local/tmp/en-ru.$k" > /dev/null
  adb shell run-as $A mkdir -p app_flutter/parts/light
  adb shell run-as $A cp "/data/local/tmp/en-ru.$k" "app_flutter/parts/light/en-ru.$k"
done
adb shell input keyevent HOME; adb shell am force-stop $A
adb shell "am start -W -n $A/.TranslateActivity -a android.intent.action.PROCESS_TEXT -t text/plain --es android.intent.extra.PROCESS_TEXT 'Where is my hat?'" > /dev/null
sleep 25
adb exec-out screencap -p > again/9_chosen.png
adb shell uiautomator dump /sdcard/u.xml > /dev/null; adb shell cat /sdcard/u.xml > again/9_chosen.xml
grep -qi "шляпа" again/9_chosen.xml && grep -q "ЗАМЕНИТЬ" again/9_chosen.xml || { echo "chosen text: NOT TRANSLATED" | tee -a again/result.txt; bad=1; }
adb shell cmd package query-activities -a android.intent.action.PROCESS_TEXT -t text/plain | grep -q TranslateActivity || { echo "chosen text: NOT OFFERED" | tee -a again/result.txt; bad=1; }
# Languages that are not there yet: said so, and the app opens from it.
adb shell input keyevent BACK
adb shell "am start -W -n $A/.TranslateActivity -a android.intent.action.PROCESS_TEXT -t text/plain --es android.intent.extra.PROCESS_TEXT '我的帽子在哪里'" > /dev/null
sleep 6
adb exec-out screencap -p > again/10_no_language.png
adb shell uiautomator dump /sdcard/u.xml > /dev/null; adb shell cat /sdcard/u.xml > again/10_no_language.xml
grep -q "ОТКРЫТЬ В NOTTY" again/10_no_language.xml || { echo "no language: NOT SAID" | tee -a again/result.txt; bad=1; }
adb logcat -d > again/logcat.txt
grep "again: " again/logcat.txt | tail -120
exit $bad
