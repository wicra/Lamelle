"""The app installed by release.py replaces itself, on the connected emulator, with a next version: the same file, which a
stand-in GitHub on this computer calls 99.0.0. First with the user in front of it, then alone. Usage: update.py <apk>
"""

import base64
import hashlib
import json
import pathlib
import re
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from phone import APP, adb, button, process, screen, start, tap, touch, wait

FILE = pathlib.Path(sys.argv[1]).read_bytes()
FOLDER = f"/data/data/{APP}/files"


class GitHub(BaseHTTPRequestHandler):
    def do_GET(self):
        # As the phone sees this computer.
        address = f"http://10.0.2.2:{self.server.server_port}"
        if self.path.endswith("/releases/latest"):
            file = {"name": "Lamelle-99.0.0.apk", "size": len(FILE), "url": f"{address}/file", "digest": "sha256:" + hashlib.sha256(FILE).hexdigest()}
            release = {"tag_name": "v99.0.0", "body": "- Une version d'essai.", "published_at": "2099-01-01T00:00:00Z", "assets": [file]}
            content = json.dumps(release).encode()
        elif self.path == "/file":
            content = FILE
        else:
            return self.send_error(404)
        self.send_response(200)
        self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        self.wfile.write(content)


def installed():
    """When the app was put in place."""
    return re.search(r"lastUpdateTime=(.*)", adb("shell", "dumpsys", "package", APP)).group(1)


def replaced(since, by=None, seconds=150):
    """Waits for another version, touching again what should bring it."""
    end, last = time.time() + seconds, 0
    while time.time() < end:
        if installed() != since:
            return
        seen = screen()
        asked = button(seen, "update", "install") if any("update this app" in label.lower() for label, _ in seen) else None
        if asked:
            print("Android asked to confirm.", flush=True)
            touch(asked)
        elif by and time.time() - last > 40:
            found = dict(seen).get(by)
            if found:
                print("touched", by, flush=True)
                touch(found)
                last = time.time()
        time.sleep(2)
    raise SystemExit(f"The app was not replaced. On the screen: {[label for label, _ in screen()]}")


def main():
    server = ThreadingHTTPServer(("0.0.0.0", 0), GitHub)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    if "root" not in adb("shell", "id"):
        raise SystemExit("This emulator does not let the test write in the folder of the app.")
    adb("shell", "am", "force-stop", APP)
    # With the owner and the label of another file of the app.
    config = json.dumps({"server": f"http://10.0.2.2:{server.server_port}"})
    adb("shell", f"cd {FOLDER} && cp -p app.json updates.json && echo '{config}' > updates.json && restorecon updates.json")

    # It has just looked at the real GitHub, and would not look again for some hours.
    known = json.loads(adb("shell", f"cat {FOLDER}/app.json"))
    known.get("updates", {}).pop("checked", None)
    text = base64.b64encode(json.dumps(known).encode()).decode()
    adb("shell", f"cd {FOLDER} && echo {text} | base64 -d > known.json && cat known.json > app.json && rm known.json")

    before = installed()
    start()
    wait("Objets", seconds=120)
    end = time.time() + 120
    while not any("Installer la version 99.0.0" in label for label, _ in screen()):
        if time.time() > end:
            raise SystemExit(f"The version was not fetched. On the screen: {[label for label, _ in screen()]}")
        if any("À propos" in label for label, _ in screen()):
            adb("shell", "input", "keyevent", "KEYCODE_BACK")  # closes the menu
            time.sleep(2)
        tap("Menu", then="À propos", exact=True)
    print("The next version was found and fetched.")
    tap("Installer la version 99.0.0", then="Installer maintenant")
    tap("Installer maintenant", then="Ouvrir la page")
    tap("Ouvrir la page", then="Allow from this source")
    for _ in range(3):
        touch(wait("Allow from this source"))
        time.sleep(3)
        if "allow" in adb("shell", "cmd", "appops", "get", APP, "REQUEST_INSTALL_PACKAGES"):
            break
    if process():
        adb("shell", "input", "keyevent", "KEYCODE_BACK")
        replaced(before)
    else:
        print("Android stopped the app when it was allowed to install.")
        start()
        replaced(before, by="Installer maintenant")
    print("Replaced with the user in front of it.")
    notes = adb("shell", "dumpsys", "notification", "--noredact")
    if "La nouvelle version est install" not in notes:
        raise SystemExit("No notification to open it again.")

    before, since = installed(), time.time()
    start()
    wait("Objets", seconds=120)
    print("The plate came back.")
    adb("shell", "input", "keyevent", "KEYCODE_HOME")
    # Android asks the user about an app that was replaced less than 30 seconds ago.
    time.sleep(max(5.0, since + 45 - time.time()))
    print(adb("shell", "cmd", "jobscheduler", "run", "-f", APP, "1").strip())
    replaced(before)
    print("Replaced while nobody used the phone.")
    start()
    wait("Objets", seconds=120)
    print("The app updates itself.")


main()
