"""Touches the app installed on the connected emulator as people do, and finds what to touch as a screen reader would."""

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
        # Asked by Android the first time the app works for long, over whatever is on the screen.
        if any("to send you notifications" in label for label, _ in seen):
            x, y = dict(seen)["Allow"]
            adb("shell", "input", "tap", str(x), str(y))
            print("Notifications are allowed.", flush=True)
        time.sleep(0.7)
    raise SystemExit(f"« {text} » never came. On the screen: {[label for label, _ in seen]}")


def tap(text, exact=False):
    x, y = wait(text, exact=exact)
    adb("shell", "input", "tap", str(x), str(y))
    print("touched", text, flush=True)
    time.sleep(1)


def process():
    return adb("shell", "pidof", APP).strip()


def start():
    adb("shell", "am", "start", "-W", "-n", f"{APP}/.MainActivity")
