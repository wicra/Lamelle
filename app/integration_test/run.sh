#!/usr/bin/env bash
# Runs the app test on the connected phone or emulator, with pictures of the screen and the log in build/emulator.
set -uo pipefail
out=build/emulator
mkdir -p "$out"
adb logcat -c
adb logcat -v time > "$out/logcat.txt" &
log=$!
(
  n=0
  while sleep 3; do
    adb exec-out screencap -p > "$out/$(printf '%03d' $n).png" || true
    n=$((n + 1))
  done
) &
shots=$!
flutter test integration_test/app_test.dart -d "$(adb devices | awk 'NR == 2 { print $1 }')"
status=$?
kill $shots $log 2>/dev/null
if [ $status -ne 0 ]; then
  echo "---- What the phone says"
  grep -aE 'AndroidRuntime|FATAL|DEBUG  |libc  |flutter |slicer|lowmemorykiller|ANR in' "$out/logcat.txt" | tail -120
fi
exit $status
