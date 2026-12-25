"""Installs the app that has a test inside (app_test.dart) on the connected emulator, and follows it. Usage: inside.py <apk>"""

import subprocess
import sys
import threading

from phone import APP, adb, start


def main():
    adb("uninstall", APP)
    print(adb("install", sys.argv[1], seconds=300).strip(), flush=True)
    adb("logcat", "-c")
    said = subprocess.Popen(
        ["adb", "logcat", "-v", "time", "-s", "flutter", "slicer", "AndroidRuntime:E", "DEBUG", "libc:F"],
        stdout=subprocess.PIPE, text=True, errors="replace",
    )
    late = threading.Timer(420, said.kill)
    late.daemon = True
    late.start()
    start()
    for line in said.stdout:
        print(line.rstrip()[:300], flush=True)
        if "All tests passed!" in line:
            return
        if "Some tests failed" in line or "FATAL EXCEPTION" in line:
            raise SystemExit("The test failed.")
    raise SystemExit("The phone says nothing more.")


main()
