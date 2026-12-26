"""Uses the app that people install as they do, from its first screen to the G-code, on the connected emulator.

The other test runs a debug build with the test inside. This one only touches the screen. Usage: release.py <apk>
"""

import sys
import time

from phone import APP, adb, opening, process, screen, start, tap, wait


def keyboard():
    return "mInputShown=true" in adb("shell", "dumpsys", "input_method")


def write():
    """A word on the object, with the keyboard of Android: it must come, stay, and what it types must arrive."""
    adb("shell", "settings", "put", "secure", "show_ime_with_hard_keyboard", "1")
    left, right = wait("Déplacer"), wait("Plus", exact=True)
    for _ in range(10):
        if any(label == "Texte, logo" for label, _ in screen()):
            break
        adb("shell", "input", "swipe", str(right[0] - 160), str(left[1]), str(left[0]), str(left[1]), "400")
    tap("Texte, logo", then="Police et style")
    time.sleep(6)
    if not keyboard():
        raise SystemExit("The keyboard did not come, or went away.")
    adb("shell", "input", "text", "Zoe")
    wait("Zoe", seconds=30)
    if not keyboard():
        raise SystemExit("The keyboard went away while typing.")
    tap("Terminé", then="Relief")
    tap("Fermer", then="Déplacer")
    print("A word was typed.")


def main():
    adb("uninstall", APP)
    # A second later Android still ends what it knew of this app, and with it the new one, if it has started already.
    time.sleep(5)
    print(adb("install", sys.argv[1], seconds=180).strip())
    opening("build/emulator/opening")
    wait("Quelle est votre imprimante", seconds=120)
    tap("Centauri 2", then="0,4 mm", exact=True)
    tap("0,4 mm", then="Plus tard")
    tap("Plus tard", then="Formes")
    tap("Formes", then="Cylindre")
    tap("Cylindre", then="20 × 20 × 20 mm")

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

    write()
    tap("Ne plus sélectionner", then="Découper")
    tap("Découper", then="durée", seconds=240)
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
