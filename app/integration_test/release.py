"""Uses the app that people install as they do, from its first screen to the G-code, on the connected emulator.

The other test runs a debug build with the test inside. This one only touches the screen, and finds what to touch as a
screen reader would. Usage: release.py <apk> <folder for the screens>
"""

import re
import subprocess
import sys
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


def main():
    adb("uninstall", APP)
    print(adb("install", sys.argv[1], seconds=180).strip())
    start()
    wait("Quelle est votre imprimante", seconds=120)
    tap("Centauri 2", exact=True)
    tap("0,4 mm")
    tap("Plus tard")
    tap("Formes")
    tap("Cylindre")
    wait("20 × 20 × 20 mm")

    # Another look for the phone: Android makes the screen again, in the same process.
    before = process()
    looks = ["gestural", "threebutton"]
    for look in looks:
        adb("shell", "cmd", "overlay", "enable-exclusive", "--category", f"com.android.internal.systemui.navbar.{look}")
        time.sleep(4)
        wait("20 × 20 × 20 mm", seconds=40)
    made_again = adb("logcat", "-d", "-v", "brief").count("screen made again")
    if before != process():
        raise SystemExit("The app was started again instead of keeping its plate.")
    print(f"The plate stayed. Screens made again: {made_again}")

    tap("Ne plus sélectionner")
    tap("Découper")
    wait("durée", seconds=120)
    print("Sliced.")

    # Out of memory while in the background: the plate comes back with the app.
    adb("shell", "input", "keyevent", "KEYCODE_HOME")
    time.sleep(4)
    adb("shell", "am", "kill", APP)
    time.sleep(1)
    if process():
        print("Android kept the app in memory.")
    start()
    wait("Objets", seconds=120)
    print("The plate came back.")
    print("The release works.")


main()
