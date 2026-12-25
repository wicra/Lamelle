"""Time and memory of the engine beside the official ElegooSlicer, on the same projects and the same computer.

    SLICER_ENGINE_LIB=... SLICER_RESOURCES=... ELEGOO_SLICER=/opt/slicer python3 bench.py [runs]

Both start, open a project, slice it and write its G-code. The best of the runs is kept: the others tell what else the computer did.
The engine leaves a core to the phone, so the desktop is measured twice: with as many cores as the engine uses, and with all.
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


def prepare(folder):
    """The projects, in a process of their own: a child begins with the memory of its parent, which would be counted."""
    from engine import Engine

    engine = Engine(LIBRARY, RESOURCES, f"{folder}/data", f"{folder}/temp")
    engine("printer.select", preset="Elegoo Centauri 2 0.4 nozzle")
    vase(f"{folder}/vase.stl", 1000, 500)
    projects = {}

    def project(title, copies=1, supports=False, **file):
        engine("clear")
        engine("config.set", type="print", values={"enable_support": supports, "support_type": "tree(auto)"})
        objects = engine("model.add", settings=False, **file)["objects"]
        if copies > 1:
            engine("duplicate", objects=objects, copies=copies - 1)
            engine("arrange")
        projects[title] = f"{folder}/{len(projects)}.3mf"
        engine("project.save", path=projects[title])

    project("Benchy", ready="benchy", name="Benchy")
    project("Lapin de Stanford, supports en arbre", ready="bunny", name="Bunny", supports=True)
    project("Test complet d’Autodesk", ready="fdm-test", name="Test")
    project("Vase d’un million de triangles", path=f"{folder}/vase.stl", name="vase.stl")
    project("Plateau de 9 Benchy", ready="benchy", name="Benchy", copies=9)
    print(json.dumps(projects))


def main():
    here = pathlib.Path(__file__).resolve()
    sys.path.insert(0, str(here.parent))
    if sys.argv[1:2] == ["prepare"]:
        return prepare(sys.argv[2])
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 3
    official = dict(os.environ, LD_LIBRARY_PATH=f"{DESKTOP}/bin:{DESKTOP}/lib:{DESKTOP}/usr/lib")
    with tempfile.TemporaryDirectory() as folder:
        for name, project in json.loads(measure([sys.executable, str(here), "prepare", folder])[2].splitlines()[-1]).items():
            ours, theirs, all_cores = [], [], []
            for run in range(runs):
                pathlib.Path(f"{folder}/{run}").mkdir(exist_ok=True)
                spent, memory, said = measure([sys.executable, "-c", ALONE, str(here.parent), LIBRARY, RESOURCES, f"{folder}/{run}", project, f"{folder}/ours.gcode"])
                ours.append((spent, memory, json.loads(said.splitlines()[-1])["slicing"]))
                pathlib.Path(f"{folder}/out").mkdir(exist_ok=True)
                desktop = ["xvfb-run", "-a", f"{DESKTOP}/bin/elegoo-slicer", "--slice", "0", "--outputdir", f"{folder}/out", project]
                cores = sorted(os.sched_getaffinity(0))
                theirs.append(measure(["taskset", "-c", ",".join(map(str, cores[1:] or cores)), *desktop], official)[:2])
                all_cores.append(measure(desktop, official)[:2])
            (spent, memory, slicing), (spent2, memory2), (spent3, _) = [[min(column) for column in zip(*runs)] for runs in (ours, theirs, all_cores)]
            print(f"| {name} | {spent:.1f} s | {spent2:.1f} s | {spent3:.1f} s | {memory:.0f} Mo | {memory2:.0f} Mo | {slicing:.1f} s |", flush=True)


if __name__ == "__main__":
    main()
