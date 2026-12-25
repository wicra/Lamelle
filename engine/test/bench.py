"""Time and memory of the engine beside the official ElegooSlicer, on the same projects and the same computer.

    SLICER_ENGINE_LIB=... SLICER_RESOURCES=... ELEGOO_SLICER=/opt/slicer python3 bench.py [runs]

Both start, open a project, slice it and write its G-code. The best of the runs is kept: the others tell what else the computer did.
Prints a table for docs/PERFORMANCES.md.
"""
import json
import math
import os
import pathlib
import struct
import subprocess
import sys
import tempfile
import time

LIBRARY, RESOURCES, DESKTOP = os.environ["SLICER_ENGINE_LIB"], os.environ["SLICER_RESOURCES"], os.environ["ELEGOO_SLICER"]

# One process, one project: what the app does, without its screens.
ALONE = """
import json, sys, time
sys.path.insert(0, sys.argv[1])
from engine import Engine
engine = Engine(sys.argv[2], sys.argv[3], sys.argv[4] + "/data", sys.argv[4] + "/temp")
engine("project.open", path=sys.argv[5])
start = time.monotonic()
engine("slice")
engine("gcode.save", path=sys.argv[6])
print(json.dumps({"slicing": time.monotonic() - start}))
"""


def vase(path, sides, rings):
    """A twisted vase, full of small triangles."""
    points = []
    for ring in range(rings + 1):
        for side in range(sides):
            angle = 2 * math.pi * side / sides + ring / rings
            radius = 30 + 7 * math.sin(3 * ring / rings) + 1.5 * math.cos(9 * angle)
            points.append((radius * math.cos(angle), radius * math.sin(angle), 80 * ring / rings))
    around = [(side, (side + 1) % sides) for side in range(sides)]
    faces = [f for ring in range(0, rings * sides, sides) for a, b in around
             for f in ((ring + a, ring + b, ring + b + sides), (ring + a, ring + b + sides, ring + a + sides))]
    points += [(0, 0, 0), (0, 0, 80)]
    faces += [f for a, b in around for f in ((-2, b, a), (-1, rings * sides + a, rings * sides + b))]
    with open(path, "wb") as file:
        file.write(b"\0" * 80 + struct.pack("<I", len(faces)))
        for face in faces:
            file.write(struct.pack("<12fH", 0, 0, 0, *(c for i in face for c in points[i]), 0))


def measure(command, env=None):
    """Seconds, and the memory of its largest process in MB."""
    start = time.monotonic()
    process = subprocess.Popen(command, env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    said = process.stdout.read()
    _, status, usage = os.wait4(process.pid, 0)
    assert status == 0, (command, said[-2000:])
    return time.monotonic() - start, usage.ru_maxrss / 1024, said


def main():
    here = pathlib.Path(__file__).parent
    sys.path.insert(0, str(here))
    from engine import Engine

    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 3
    with tempfile.TemporaryDirectory() as folder:
        engine = Engine(LIBRARY, RESOURCES, f"{folder}/data", f"{folder}/temp")
        engine("printer.select", preset="Elegoo Centauri 2 0.4 nozzle")
        vase(f"{folder}/vase.stl", 1000, 500)
        pieces = {
            "Benchy": [dict(ready="benchy", name="Benchy")],
            "Lapin de Stanford, supports en arbre": [dict(ready="bunny", name="Bunny")],
            "Test complet d’Autodesk": [dict(ready="fdm-test", name="Test")],
            "Vase d’un million de triangles": [dict(path=f"{folder}/vase.stl", name="vase.stl")],
            "Plateau de 9 Benchy": [dict(ready="benchy", name="Benchy")],
        }
        projects = {}
        for name, files in pieces.items():
            engine("clear")
            engine("config.set", type="print", values={"enable_support": "arbre" in name, "support_type": "tree(auto)"})
            for file in files:
                objects = engine("model.add", settings=False, **file)["objects"]
            if "9" in name:
                engine("duplicate", objects=objects, copies=8)
                engine("arrange")
            projects[name] = f"{folder}/{len(projects)}.3mf"
            engine("project.save", path=projects[name])
            engine("config.set", type="print", values={"enable_support": False})
        engine("clear")
        engine("memory", trim=True)

        official = dict(os.environ, LD_LIBRARY_PATH=f"{DESKTOP}/bin:{DESKTOP}/lib:{DESKTOP}/usr/lib")
        for name, project in projects.items():
            ours, theirs = [], []
            for run in range(runs):
                pathlib.Path(f"{folder}/{run}").mkdir(exist_ok=True)
                spent, memory, said = measure([sys.executable, "-c", ALONE, str(here), LIBRARY, RESOURCES, f"{folder}/{run}", project, f"{folder}/ours.gcode"])
                ours.append((spent, memory, json.loads(said.splitlines()[-1])["slicing"]))
                out = pathlib.Path(f"{folder}/out")
                out.mkdir(exist_ok=True)
                theirs.append(measure(["xvfb-run", "-a", f"{DESKTOP}/bin/elegoo-slicer", "--slice", "0", "--outputdir", str(out), project], official)[:2])
            best = [min(column) for column in zip(*ours)], [min(column) for column in zip(*theirs)]
            print(f"| {name} | {best[0][0]:.1f} s | {best[1][0]:.1f} s | {best[0][1]:.0f} Mo | {best[1][1]:.0f} Mo | {best[0][2]:.1f} s |", flush=True)


if __name__ == "__main__":
    main()
