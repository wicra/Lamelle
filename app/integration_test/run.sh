#!/usr/bin/env bash
# Tries the app on the connected phone or emulator, with pictures of the screen and the log in build/emulator. First:
# flutter build apk --debug --target integration_test/app_test.dart, copied to phone/test.apk,
# and flutter build apk --release, copied to phone/release.apk.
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

drawing() { grep -i 'graphics adapter\|vulkan device' "${PHONE_LOG:-/dev/null}" || true; }

# What the emulator was doing when it died, from what the system kept of it.
autopsy() {
  local core
  for _ in $(seq 60); do pgrep -f qemu-system > /dev/null || break; sleep 1; done # it may still be writing it
  echo "---- The last lines of the phone:"
  tail -40 "$out/logcat.txt" | cut -c1-220
  echo "---- and of the emulator:"
  tail -30 "$PHONE_LOG" | grep -v androidboot | cut -c1-300
  free -m
  core=$(ls -t /tmp/core.* 2>/dev/null | head -1)
  [ -n "$core" ] || { echo "It left nothing."; return; }
  command -v gdb > /dev/null || { sudo -n apt-get update -qq; sudo -n apt-get install -y -qq gdb; } > /dev/null 2>&1
  sudo -n chmod a+r "$core"
  echo "---- Where it was ($(du -h "$core" | cut -f1)):"
  # Of a long line, the name of the function and, at its end, that of the library.
  timeout 240 gdb -q -batch -ex 'set print frame-arguments none' -ex 'bt 40' -ex 'x/3i $pc' -ex 'info registers rip rsp' -ex 'info threads' \
    "$ANDROID_HOME/emulator/qemu/linux-x86_64/qemu-system-x86_64-headless" "$core" 2>&1 \
    | grep -v '^\[New LWP\|^warning' | awk '{ if (length($0) > 230) $0 = substr($0, 1, 150) " … " substr($0, length($0) - 75); print }' | head -120
  sudo -n rm -f "$core"
}

# The emulator itself dies now and then. Only then, a test starts again on a new one, which may draw in another way: what fails on a
# phone that lives fails for good.
others=(host swiftshader host)
reborn() {
  [ -n "${PHONE:-}" ] && [ ${#others[@]} -gt 0 ] && [ "$(timeout 20 adb get-state 2>/dev/null)" != device ] || return 1
  echo "---- The emulator died."
  autopsy
  pkill -f qemu-system
  sleep 3
  echo "---- The same test on a new one, that draws with: ${others[0]}"
  # shellcheck disable=SC2086
  "$ANDROID_HOME/emulator/emulator" -port 5554 -avd test ${PHONE/-gpu host/-gpu ${others[0]}} -wipe-data > "$PHONE_LOG" 2>&1 &
  others=("${others[@]:1}")
  timeout 300 adb wait-for-device || return 1
  for _ in $(seq 100); do
    [ "$(timeout 20 adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && break
    sleep 3
  done
  for scale in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $scale 0.0; done
  prepare
  drawing
}

try() {
  local status
  until "$@"; do
    status=$?
    reborn || return $status
  done
}

# The app that people install is compiled and shrunk differently from the one with a test inside.
inside() { timeout -k 20 600 python3 -u integration_test/inside.py phone/test.apk; }
release() { timeout -k 20 900 python3 -u integration_test/release.py phone/release.apk; }
update() { timeout -k 20 600 python3 -u integration_test/update.py phone/release.apk; }
follow() { timeout -k 20 900 python3 -u integration_test/follow.py; }
release_then_update() { release && follow && update; }
heavy() { timeout -k 20 900 python3 -u integration_test/heavy.py phone/release.apk; }

prepare
drawing
(
  n=0
  while sleep 3; do
    timeout 20 adb exec-out screencap -p > "$out/$(printf '%03d' $n).png" 2>/dev/null || true
    n=$((n + 1))
  done
) &
shots=$!
# None may wait for ever: the pictures and the log say more than a job that was cut.
try inside && try release_then_update && try heavy
status=$?
sleep 4 # one more picture
kill $shots $log 2>/dev/null
df -h / | tail -1
if [ $status -ne 0 ]; then
  echo "---- What the phone says"
  grep -aE 'AndroidRuntime|FATAL|DEBUG  |libc  |flutter |slicer|lowmemorykiller|ANR in|PackageInstaller|PackageManager' "$out/logcat.txt" \
    | grep -avE 'D/AndroidRuntime|I/AndroidRuntime|CoreBackPreview|ImeTracker' | tail -120 | cut -c1-300
fi
# The pictures, small enough for the log: "sed" the lines between the marks, then "base64 -d".
if python3 -m pip install --quiet --break-system-packages pillow 2>/dev/null || python3 -c 'import PIL'; then
  echo "::group::Pictures"
  python3 integration_test/sheet.py "$out" | base64 -w 200
  echo "::endgroup::"
  if [ -d "$out/opening" ]; then
    echo "::group::Opening"
    python3 integration_test/sheet.py "$out/opening" | base64 -w 200
    echo "::endgroup::"
  fi
fi
exit $status
