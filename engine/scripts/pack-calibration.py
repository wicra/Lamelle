"""Objects of the calibration prints, and the models ready to print. Most are compressed with Draco: unpacked here, so that the engine
needs no decoder. Beside <output folder>, which is for the first ones, the second ones go in "models".

    python3 pack-calibration.py <elegooslicer sources> <output folder> <folder with DracoPy and numpy>

A mesh becomes: number of points and triangles (int32), points (3 float32), triangles (3 int32), little endian.
"""
import pathlib
import shutil
import struct
import sys

source, out = pathlib.Path(sys.argv[1]) / "resources" / "calib", pathlib.Path(sys.argv[2])
sys.path.insert(0, sys.argv[3])
import DracoPy
import numpy

TOWERS = {
    "temperature": "temperature_tower/temperature_tower.drc",
    "pressure": "pressure_advance/tower_with_seam.drc",
    "retraction": "retraction/retraction_tower.drc",
    "volumetric": "volumetric_speed/SpeedTestStructure.drc",
    "line": "pressure_advance/pressure_advance_test.drc",
    "vfa": "vfa/vfa.drc",
    "ringing": "input_shaping/ringing_tower.drc",
    "fast": "input_shaping/fast_tower_test.drc",
    "corners": "cornering/SCV-V2.drc",
}
PLATES = {"flow": "filament_flow/Orca-LinearFlow.3mf", "flow-fine": "filament_flow/Orca-LinearFlow_fine.3mf"}

# Those of the menu of the desktop, without the ones that only carry its logo.
MODELS = {
    "benchy": "3DBenchy.drc",
    "cube": "elegoo_cube.stl",
    "tolerance": "OrcaToleranceTest.drc",
    "fdm-test": "ksr_fdmtest_v4.drc",
    "cat": "calicat.drc",
    "voron-cube": "Voron_Design_Cube_v7.drc",
    "bunny": "Stanford_Bunny.drc",
    "strings": "Elegoo_stringhell.3mf",
}


def read(path):
    data = path.read_bytes()
    if path.suffix == ".drc":
        mesh = DracoPy.decode(data)
        return numpy.asarray(mesh.points, "<f4"), numpy.asarray(mesh.faces, "<i4")
    corners = numpy.frombuffer(data, numpy.dtype([("normal", "<f4", 3), ("corners", "<f4", (3, 3)), ("rest", "<u2")]), offset=84)["corners"]
    points, places = numpy.unique(corners.reshape(-1, 3), axis=0, return_inverse=True)
    return points.astype("<f4"), places.reshape(-1, 3).astype("<i4")


def pack(path, to):
    points, triangles = read(path)
    assert len(triangles) and triangles.min() >= 0 and triangles.max() < len(points), path
    to.write_bytes(struct.pack("<ii", len(points), len(triangles)) + points.tobytes() + triangles.tobytes())


models = out.parent / "models"
for folder in (out, models):
    folder.mkdir(parents=True, exist_ok=True)
for name, path in TOWERS.items():
    pack(source / path, out / f"{name}.mesh")
for name, path in PLATES.items():
    shutil.copyfile(source / path, out / f"{name}.3mf")
for name, path in MODELS.items():
    path = source.parent / "handy_models" / path
    if path.suffix == ".3mf":
        shutil.copyfile(path, models / f"{name}.3mf")
    else:
        pack(path, models / f"{name}.mesh")
