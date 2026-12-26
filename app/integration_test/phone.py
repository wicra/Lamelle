"""Touches the app installed on the connected emulator as people do, and finds what to touch as a screen reader would."""

import os
import re
import subprocess
import time
import xml.etree.ElementTree as ElementTree

APP = "com.wicramachine.slicer_mobile"


def adb(*command, seconds=60):
    try:
        done = subprocess.run(["adb", *command], capture_output=True, timeout=seconds, check=False)
        return done.stdout.decode(errors="replace") + done.stderr.decode(errors="replace")
    except subprocess.TimeoutExpired:
        return ""


def screen():
    """What is on the screen: [(text, centre)]."""
    dump = adb("exec-out", "uiautomator", "dump", "/dev/tty", seconds=30)
    end = dump.rfind("</hierarchy>")
    if end < 0:
        return []
    found = []
    for node in ElementTree.fromstring(dump[dump.index("<?xml") : end + 12]).iter("node"):
        text = " ".join(node.get(name) or "" for name in ("text", "content-desc", "hint")).strip()
        left, top, right, bottom = map(int, re.findall(r"-?\d+", node.get("bounds", "[0,0][0,0]")))
        if text and right > left and bottom > top:
            found.append((text, ((left + right) // 2, (top + bottom) // 2)))
    return found


def wait(text, seconds=90, exact=False):
    end = time.time() + seconds
    seen = []
    while time.time() < end:
        seen = screen()
        for label, centre in seen:
            if label == text or (not exact and text in label):
                return centre
        allow(seen)
        time.sleep(0.7)
    raise SystemExit(f"« {text} » never came. On the screen: {[label for label, _ in seen]}")


def touch(centre):
    adb("shell", "input", "tap", *map(str, centre))


def tap(text, then, exact=False, seconds=120):
    """Touches it, until what comes [then] is there: a touch while Android makes the screen again is lost, and people touch again."""
    end, last, seen = time.time() + seconds, 0, []
    while time.time() < end:
        seen = screen()
        if any(then in label for label, _ in seen):
            return
        found = next((centre for label, centre in seen if label == text or (not exact and text in label)), None)
        if not found:
            allow(seen)
        elif time.time() - last > 20:
            print("touched" if last == 0 else "touched again:", text, flush=True)
            touch(found)
            last = time.time()
        time.sleep(0.7)
    raise SystemExit(f"« {text} » did not lead to « {then} ». On the screen: {[label for label, _ in seen]}")


def button(seen, *names):
    """Where one of these buttons of Android is: they are in capitals on some phones."""
    return next((centre for label, centre in seen if label.lower() in names), None)


def allow(seen):
    """Asked by Android the first time the app works for long, over whatever is on the screen."""
    if any("to send you notifications" in label for label, _ in seen):
        found = button(seen, "allow")
        if found:
            touch(found)
            print("Notifications are allowed.", flush=True)


def process():
    return adb("shell", "pidof", APP).strip()


def start():
    adb("shell", "am", "start", "-W", "-n", f"{APP}/.MainActivity")


def opening(folder):
    """Opens the app as the home screen does, with the logo that Android draws meanwhile, and takes pictures of it in this folder."""
    adb("shell", "mkdir", "-p", "/sdcard/opening")
    pictures = subprocess.Popen(["adb", "shell", "for i in 0 1 2 3 4 5 6 7 8 9; do screencap -p /sdcard/opening/$i.png; done"])
    adb("shell", "am", "start", "-n", f"{APP}/.MainActivity", "--splashscreen-show-icon")
    pictures.wait(timeout=60)
    os.makedirs(folder, exist_ok=True)
    adb("pull", "/sdcard/opening/.", folder)
