"""The app sends a print and follows it to its end, on the connected emulator, for a user who leaves as soon as the file is on its way,
puts the app away, and whose phone sleeps. The printer is a stand-in on this computer. After release.py. Usage: follow.py
"""

import json
import re
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from phone import APP, adb, allow, process, screen, start, tap, touch, wait

FOLDER = f"/data/data/{APP}/files"
print_state = {"state": "standby", "progress": 0}
asked = []
sent = []
arriving = threading.Event()


class Klipper(BaseHTTPRequestHandler):
    def do_POST(self):
        if self.path.startswith("/server/files/upload"):
            # Slowly: Android puts to sleep an app that nobody sees, after a few seconds.
            arriving.set()
            left = int(self.headers["Content-Length"])
            size, piece = left, left // 40 + 1
            while left > 0:
                left -= len(self.rfile.read(min(piece, left)))
                time.sleep(1)
            sent.append(size)
        elif self.path.startswith("/printer/print/start"):
            print_state.update(state="printing", progress=0.42)
        self.answer({"result": "ok"})

    def do_GET(self):
        asked.append(time.time())
        status = {
            "print_stats": {"state": print_state["state"], "filename": "vase.gcode", "print_duration": 4200, "info": {"current_layer": 84, "total_layer": 200}},
            "virtual_sdcard": {"progress": print_state["progress"]},
            "extruder": {"temperature": 210.0, "target": 210.0},
            "heater_bed": {"temperature": 60.0, "target": 60.0},
        }
        self.answer({"result": {"status": status}})

    def answer(self, reply):
        content = json.dumps(reply).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    def log_message(self, *_):
        pass


def told(text, seconds=150):
    """Waits for a notification."""
    end = time.time() + seconds
    while time.time() < end:
        if text in adb("shell", "dumpsys", "notification", "--noredact").replace("\u00a0", " "):
            return print("The phone says:", text, flush=True)
        time.sleep(3)
    last = f"{time.time() - asked[-1]:.0f} s ago" if asked else "never"
    raise SystemExit(f"The phone never said « {text} ». Files received: {sent}. The printer was asked {len(asked)} times, last: {last}.")


def coming():
    """Whether the file is on its way, once the user has answered what Android asks first."""
    for _ in range(20):
        if arriving.wait(1):
            return True
        allow(screen())
    return False


def main():
    server = ThreadingHTTPServer(("0.0.0.0", 0), Klipper)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    if "root" not in adb("shell", "id"):
        raise SystemExit("This emulator does not let the test write in the folder of the app.")
    adb("shell", "am", "force-stop", APP)
    # A printer of the user, and the plate of its model.
    printers = json.dumps([{"kind": "klipper", "name": "Atelier", "host": f"10.0.2.2:{server.server_port}", "code": ""}])
    adb("shell", f"cd {FOLDER} && cp -p app.json printers.json && echo '{printers}' > printers.json && restorecon printers.json")
    changed = "s/Elegoo Centauri 2 0.4 nozzle/Elegoo Neptune 4 Pro 0.4 nozzle/"
    adb("shell", f"cd {FOLDER} && cp -p app.json kept.json && sed '{changed}' kept.json > app.json && restorecon app.json")
    start()
    wait("Objets", seconds=120)
    tap("Découper", then="durée", seconds=240)
    tap("Imprimer", then="Me prévenir", exact=True)
    wait("Le plateau de l’imprimante est vide")
    for _ in range(4):
        touch(wait("Le plateau de l’imprimante est vide"))
        time.sleep(2)
        touch(wait("Envoyer et imprimer"))
        if coming():
            break
    else:
        raise SystemExit("Nothing was sent.")
    before = process()

    # The user leaves while the file is on its way.
    adb("shell", "input", "keyevent", "KEYCODE_HOME")
    told("Envoi du fichier", seconds=20)
    told("42 % · fin")
    print("Sent while nobody looked:", sent, "bytes", flush=True)

    # Put away, as people do, on a phone that then sleeps as deep as it can.
    task = re.search(rf"taskId=(\d+): {re.escape(APP)}", adb("shell", "am", "stack", "list"))
    if not task:
        raise SystemExit("The app has no task.")
    adb("shell", "am", "stack", "remove", task.group(1))
    time.sleep(3)
    if APP in adb("shell", "am", "stack", "list"):
        raise SystemExit("The app was not put away.")
    adb("shell", "input", "keyevent", "KEYCODE_SLEEP")
    adb("shell", "dumpsys", "battery", "unplug")
    print(adb("shell", "dumpsys", "deviceidle", "force-idle").strip())
    if process() != before:
        raise SystemExit("The app stopped following when it was put away.")
    print_state["state"] = "paused"
    told("Impression en pause")
    print_state.update(state="printing", progress=0.99)
    told("99 %")
    print_state.update(state="complete", progress=1)
    told("Impression terminée")
    time.sleep(3)
    if "FollowService" in adb("shell", "dumpsys", "activity", "services", APP):
        raise SystemExit("The app still follows a print that is over.")

    # The user comes back by touching what the phone said.
    adb("shell", "dumpsys", "deviceidle", "unforce")
    adb("shell", "dumpsys", "battery", "reset")
    adb("shell", "input", "keyevent", "KEYCODE_WAKEUP")
    adb("shell", "wm", "dismiss-keyguard")
    time.sleep(2)
    adb("shell", "cmd", "statusbar", "expand-notifications")
    end = time.time() + 90
    while not any("Contrôle" in label for label, _ in screen()):
        if time.time() > end:
            raise SystemExit(f"The page of the printer did not come. On the screen: {[label for label, _ in screen()]}")
        found = next((centre for label, centre in screen() if "Impression terminée" in label), None)
        if found:
            touch(found)
        time.sleep(3)
    wait("Prête")
    # As the next tests expect it.
    adb("shell", "am", "force-stop", APP)
    adb("shell", f"cd {FOLDER} && rm printers.json && cat kept.json > app.json && rm kept.json")
    print("The app follows prints.")


main()
