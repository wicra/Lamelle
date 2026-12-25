#!/usr/bin/env bash
# Runs the app test on the connected phone or emulator, with pictures of the screen and the log in build/emulator. First:
# flutter build apk --debug --target integration_test/app_test.dart
# In the CI, PHONE has the options of the emulator, and PHONE_LOG what it says.
set -uo pipefail
out=build/emulator
mkdir -p "$out"

prepare() {
  timeout 60 adb root # the test of the update writes in the folder of the app
  timeout 120 adb wait-for-device
  adb shell settings put global hide_error_dialogs 1 # those of the other apps, on a slow machine
  # A small screen, for a computer that draws it without a graphics card, seen as large as that of a real phone.
  width=$(adb shell wm size | sed -n 's/.*: \([0-9]*\)x.*/\1/p' | tail -1)
  [ -n "$width" ] && adb shell wm density $((width * 160 / 411))
  adb logcat -c
  adb logcat -v time >> "$out/logcat.txt" &
  log=$!
}

# The emulator itself dies now and then on these busy machines. Only then, a test starts again on a new one, which draws in another
# way: what fails on a phone that lives fails for good.
others=(swangle lavapipe swiftshader)
reborn() {
  [ -n "${PHONE:-}" ] && [ ${#others[@]} -gt 0 ] && [ "$(timeout 20 adb get-state 2>/dev/null)" != device ] || return 1
  echo "---- The emulator died. Its last words:"
  tail -30 "$PHONE_LOG"
  uptime && free -m && df -h / | tail -1
  sudo -n dmesg 2>/dev/null | tail -5
  pkill -f qemu-system
  sleep 3
  # shellcheck disable=SC2086
  "$ANDROID_HOME/emulator/emulator" -port 5554 -avd test ${PHONE/-gpu software/-gpu ${others[0]}} -wipe-data >> "$PHONE_LOG" 2>&1 &
  others=("${others[@]:1}")
  timeout 300 adb wait-for-device || return 1
  for _ in $(seq 100); do
    [ "$(timeout 20 adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && break
    sleep 3
  done
  for scale in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $scale 0.0; done
  prepare
  echo "---- The same test on a new one"
}

try() {
  local status
  until "$@"; do
    status=$?
    reborn || return $status
  done
}

debug_build() {
  timeout -k 20 600 flutter drive --driver test_driver/integration_test.dart --use-application-binary build/app/outputs/flutter-apk/app-debug.apk \
    -d "$(adb devices | awk 'NR == 2 { print $1 }')"
}

# The app that people install is compiled and shrunk differently: its first screen needs the engine and its profiles.
release=build/app/outputs/flutter-apk/app-x86_64-release.apk
release_build() {
  timeout -k 20 900 python3 integration_test/release.py "$release" && timeout -k 20 600 python3 integration_test/update.py "$release"
}

prepare
[ -f "${PHONE_LOG:-}" ] && grep -iE 'gpu|vulkan|renderer|graphics' "$PHONE_LOG" | head -20
(
  n=0
  while sleep 3; do
    timeout 20 adb exec-out screencap -p > "$out/$(printf '%03d' $n).png" 2>/dev/null || true
    n=$((n + 1))
  done
) &
shots=$!
# None may wait for ever: the pictures and the log say more than a job that was cut.
try debug_build
status=$?
if [ $status -eq 0 ] && [ -f "$release" ]; then
  try release_build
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
  [ -f "${PHONE_LOG:-}" ] && tail -30 "$PHONE_LOG"
fi
# The pictures, small enough for the log: "sed" the lines between the marks, then "base64 -d".
if python3 -m pip install --quiet --break-system-packages pillow 2>/dev/null || python3 -c 'import PIL'; then
  echo "::group::Pictures"
  python3 integration_test/sheet.py "$out" | base64 -w 200
  echo "::endgroup::"
fi
exit $status
