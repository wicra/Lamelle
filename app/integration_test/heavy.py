"""A heavy object on the connected emulator: the phone has to answer all along. Usage: heavy.py <apk>

The screen is touched without a break while the app opens, slices and shows a vase of 200,000 triangles. What the main thread is
asked meanwhile tells how long it holds the interface: Android says that an app does not respond after five seconds.
"""

import math
import pathlib
import re
import struct
import sys
import tempfile
import threading
import time

import phone
from phone import APP, adb, process, start, tap, wait

LONGEST = 2.5  # seconds, on a machine of two cores that also draws without a graphics card


def vase(path, sides=500, rings=200):
    points = []
    for ring in range(rings + 1):
        for side in range(sides):
            angle = 2 * math.pi * side / sides + ring / rings
            radius = 25 + 6 * math.sin(3 * ring / rings) + 1.5 * math.cos(9 * angle)
            points.append((radius * math.cos(angle), radius * math.sin(angle), 0.2 * ring))
    around = [(side, (side + 1) % sides) for side in range(sides)]
    faces = [f for ring in range(0, rings * sides, sides) for a, b in around
             for f in ((ring + a, ring + b, ring + b + sides), (ring + a, ring + b + sides, ring + a + sides))]
    points += [(0, 0, 0), (0, 0, 0.2 * rings)]
    faces += [f for a, b in around for f in ((-2, b, a), (-1, rings * sides + a, rings * sides + b))]
    with open(path, "wb") as file:
        file.write(b"\0" * 80 + struct.pack("<I", len(faces)))
        for face in faces:
            file.write(struct.pack("<12fH", 0, 0, 0, *(c for i in face for c in points[i]), 0))


class Finger:
    """Touches the plate all the time, and asks the main thread how it is."""

    def __init__(self):
        # One finger at a time: Android would drop what comes in the middle of a gesture.
        self.free, press = threading.Lock(), phone.touch

        def touch(centre):
            with self.free:
                press(centre)
                time.sleep(0.2)

        phone.touch = touch
        self.step, self.waited, self.done = "", {}, threading.Event()
        self.threads = [threading.Thread(target=self.touch, daemon=True), threading.Thread(target=self.ask, daemon=True)]

    def __enter__(self):
        for thread in self.threads:
            thread.start()
        return self

    def __exit__(self, *_):
        self.done.set()
        for thread in self.threads:
            thread.join(30)

    def touch(self):
        way = 1
        while not self.done.is_set():
            # Beside the object, which turns the view.
            with self.free:
                adb("shell", "input", "swipe", str(270 - 150 * way), "330", str(270 + 150 * way), "350", "400")
            way = -way
            time.sleep(0.05)

    def ask(self):
        """The state of a screen is written by the main thread of its app."""
        while not self.done.is_set():
            step, before = self.step, time.time()
            text = adb("shell", "dumpsys", "activity", f"{APP}/.MainActivity", seconds=30)
            took = time.time() - before
            if "timeout" in text.lower() and "dumping" in text.lower():
                took = max(took, 5.0)
            self.waited.setdefault(step, []).append(took)
            time.sleep(0.2)


def memory():
    found = re.search(r"TOTAL PSS:\s+(\d+)", adb("shell", "dumpsys", "meminfo", APP))
    return int(found[1]) // 1024 if found else 0


def main():
    adb("uninstall", APP)
    time.sleep(5) # as in release.py
    print(adb("install", sys.argv[1], seconds=180).strip())
    start()
    wait("Quelle est votre imprimante", seconds=120)
    tap("Centauri 2", then="0,4 mm", exact=True)
    tap("0,4 mm", then="Plus tard")
    tap("Plus tard", then="Formes")
    with tempfile.TemporaryDirectory() as folder:
        file = pathlib.Path(folder) / "Vase.stl"
        vase(file)
        print(f"A vase of {file.stat().st_size / 1e6:.0f} MB")
        adb("push", str(file), "/data/local/tmp/Vase.stl")
    owner = adb("shell", "stat", "-c", "%u", f"/data/data/{APP}").strip()
    there = f"/data/data/{APP}/cache/Vase.stl"
    adb("shell", f"cp /data/local/tmp/Vase.stl {there} && chown {owner}:{owner} {there} && restorecon {there} && rm /data/local/tmp/Vase.stl")
    before = process()
    with Finger() as finger:
        time.sleep(2)
        for step, action in (
            ("open", lambda: (adb("shell", "am", "start", "-a", "android.intent.action.VIEW", "-d", f"file://{there}", "-t", "model/stl", "-n", f"{APP}/.MainActivity"),
                              wait("Ne plus sélectionner", seconds=120))),
            ("slice", lambda: (tap("Ne plus sélectionner", then="Découper"), tap("Découper", then="durée", seconds=240))),
            ("layers", lambda: time.sleep(20)),
        ):
            finger.step = step
            start_at = time.time()
            action()
            print(f"{step}: {time.time() - start_at:.0f} s, {memory()} MB", flush=True)
        finger.step = "end"
    for step, waited in finger.waited.items():
        print(f"The main thread during « {step or 'start'} »: {len(waited)} answers, {sorted(waited)[len(waited) // 2]:.2f} s usually, {max(waited):.2f} s at most")
    slow = {step: max(waited) for step, waited in finger.waited.items() if max(waited) > LONGEST}
    if process() != before or not before:
        raise SystemExit("The app stopped.")
    if f"ANR in {APP}" in adb("logcat", "-d", "-v", "brief"):
        raise SystemExit("The app did not respond.")
    if slow:
        raise SystemExit(f"The interface was held too long: {slow}")
    print("A heavy object holds nothing.")


main()
