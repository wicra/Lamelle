"""Objects of the calibration prints. The towers are compressed with Draco: unpacked here, so that the engine needs no decoder.

    python3 pack-calibration.py <elegooslicer sources> <output folder> <folder with DracoPy and numpy>

A tower becomes: number of points and triangles (int32), points (3 float32), triangles (3 int32), little endian.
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

out.mkdir(parents=True, exist_ok=True)
for name, path in TOWERS.items():
    mesh = DracoPy.decode((source / path).read_bytes())
    points, triangles = numpy.asarray(mesh.points, "<f4"), numpy.asarray(mesh.faces, "<i4")
    assert len(triangles) and triangles.min() >= 0 and triangles.max() < len(points), path
    (out / f"{name}.mesh").write_bytes(struct.pack("<ii", len(points), len(triangles)) + points.tobytes() + triangles.tobytes())
for name, path in PLATES.items():
    shutil.copyfile(source / path, out / f"{name}.3mf")
