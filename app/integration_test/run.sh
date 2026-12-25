#!/usr/bin/env bash
# Runs the app test on the connected phone or emulator, with pictures of the screen and the log in build/emulator. First:
# flutter build apk --debug --target integration_test/app_test.dart
set -uo pipefail
out=build/emulator
mkdir -p "$out"
adb root # the test of the update writes in the folder of the app
adb wait-for-device
adb shell settings put global hide_error_dialogs 1 # those of the other apps, on a slow machine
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
# Neither may wait for ever: the pictures and the log say more than a job that was cut.
timeout -k 20 600 flutter drive --driver test_driver/integration_test.dart --use-application-binary build/app/outputs/flutter-apk/app-debug.apk \
  -d "$(adb devices | awk 'NR == 2 { print $1 }')"
status=$?
# The app that people install is compiled and shrunk differently: its first screen needs the engine and its profiles.
release=build/app/outputs/flutter-apk/app-x86_64-release.apk
if [ $status -eq 0 ] && [ -f "$release" ]; then
  timeout -k 20 900 python3 integration_test/release.py "$release" && timeout -k 20 600 python3 integration_test/update.py "$release"
  status=$?
  sleep 4 # one more picture
fi
kill $shots $log 2>/dev/null
df -h / | tail -1
if [ $status -ne 0 ]; then
  echo "---- What the phone says"
  grep -aE 'AndroidRuntime|FATAL|DEBUG  |libc  |flutter |slicer|lowmemorykiller|ANR in' "$out/logcat.txt" | tail -120
  echo "---- What the machine under it says"
  free -m
  sudo -n dmesg 2>/dev/null | grep -iE 'out of memory|oom|segfault|qemu' | tail -20
fi
# The pictures, small enough for the log: "sed" the lines between the marks, then "base64 -d".
if python3 -m pip install --quiet --break-system-packages pillow 2>/dev/null || python3 -c 'import PIL'; then
  echo "::group::Pictures"
  python3 integration_test/sheet.py "$out" | base64 -w 200
  echo "::endgroup::"
fi
exit $status
