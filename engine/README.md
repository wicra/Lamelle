# On-device slicing engine

ElegooSlicer's own slicing core (`libslic3r`, version 1.5.3.5) without its desktop windows, plus the 3D view, as one
shared library with a small C API ([`src/engine.h`](src/engine.h)). The mobile app calls it with `dart:ffi`; nothing
runs on a server.

It uses the same code, the same presets and the same translations as the desktop application, so it produces the same
G-code: `SameAsDesktop` in the tests compares every command with the official build.

Not affiliated with ELEGOO. ElegooSlicer, OrcaSlicer, Bambu Studio and PrusaSlicer are AGPL-3.0, and so is this folder.

## Build and test on Linux

```bash
sudo apt-get install -y clang ninja-build cmake gettext zip unzip patch python3-pip libegl-dev libgles-dev ccache
W=$HOME/engine-work                       # about 3 GB with the sources
scripts/fetch-engine.sh $W/elegooslicer   # pinned commit
scripts/fetch-deps.sh   $W/src
CC=clang CXX=clang++ scripts/build-deps.sh $W/src $W/build $W/prefix
cmake -S . -B $W/engine -G Ninja -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
      -DELEGOO_DIR=$W/elegooslicer -DCMAKE_PREFIX_PATH=$W/prefix
ninja -C $W/engine slicer_engine          # 10 to 15 minutes on 4 cores the first time
scripts/pack-resources.sh $W/elegooslicer $W/resources   # also writes $W/resources.zip, for the app

ENGINE_LIB=$W/engine/libslicer_engine.so ENGINE_RESOURCES=$W/resources python3 test/test_engine.py
```

The dictionaries of ElegooSlicer are packed with what they lack, from `i18n/<language>.po`; `French` in `test/test_engine.py` fails when a
message or a setting has no French.

OpenCASCADE, for STEP files, is by far the longest library to build. `-DENGINE_STEP=OFF` leaves it out.

Set `ELEGOO_SLICER=/opt/slicer` (installed by `scripts/install-desktop.sh`) to also run the
comparison with the official application, and `ENGINE_TEST_OUTPUT=<folder>` to keep the pictures of the 3D view.

## Layout

| Path | Role |
|---|---|
| `src/engine.h` | C API: `sc_call(method, json)` for everything that computes, `sc_view_*` for touch and drawing. |
| `src/presets.cpp` | Printers, print settings, limits and linked settings, the session kept between two starts. |
| `src/profiles.cpp`, `src/archive.hpp` | The user's own profiles, and those of the desktop: import and export. Zip archives. |
| `src/filaments.cpp`, `src/flush.cpp` | The filaments of the plate, and what is purged between two of them. |
| `src/model.cpp` | Plate: import, move, arrange, orient, repair, undo, 3MF projects. |
| `src/plates.cpp` | The plates of a project, as `PartPlateList` of the desktop. One is on the bed, the others wait. |
| `src/cut.cpp` | Cutting an object: any direction, tenons, pins, clips, dovetail. |
| `src/ranges.cpp`, `src/ears.cpp` | Settings between two heights of an object. Brim ears. |
| `src/paint.cpp` | Painting supports, seam, colours and fuzzy skin with the finger. |
| `models/` | Models of ours that come with the app, beside those of ElegooSlicer: `model.add` with `ready`. |
| `src/emboss.cpp`, `fonts/` | Texts and drawings on an object, raised, carved or level: outlines, projection on the surface, place under the finger. |
| `src/gcode_file.cpp` | A G-code made elsewhere, on a plate of its own: who made it and for what, its layers, its time. It translates the comments of the other slicers for the reader of the desktop. |
| `src/calibration.cpp` | Test prints that tune a filament or the printer. |
| `src/tower.cpp` | Size and place of the prime tower before slicing. |
| `src/slicing.cpp`, `src/preview.cpp` | Slicing, statistics, thumbnails, layer preview. |
| `src/advisor.cpp` | The best way to print an object: measures its postures, then slices plans apart from the plate. |
| `src/view/` | OpenGL ES 3 view on its own thread, camera, picking. |
| `src/view/surface_*`, `src/system_*` | What each system has its own way to do: where the view draws, priorities of threads, memory. One file for Android and Linux, one for the iPhone. |
| `src/gui/` | Stands in for wxWidgets so that `ConfigManipulation.cpp` of the desktop compiles unchanged. |
| `src/desktop_only.cpp`, `shims/` | Replace OpenVDB, OpenSSL... and the headers of OpenCASCADE where they are not needed. |
| `patches/` | Applied to a copy in the build folder. The upstream sources are never modified. |
| `scripts/extract-ui.py` | Reads the pages and groups of settings out of `Tab.cpp`, so the app shows them in the same order. |

What the patches correct:

- `cut-surface.patch`: a corner of a letter exactly on a corner of the model stopped the program.
- `libvgcode-es.patch`: the preview of the layers with OpenGL ES. Numbers read with their full precision, the last row of a full texture
  that was lost, the small shift that keeps two lines from fighting for the same depth, and colour scales that stayed those of the
  former slicing. It also draws a long print in lighter pieces: fewer lines while the view moves, then all of them, in several
  steps between which the screen can be refreshed.
- `face-detector.patch`: splitting an object of several metres never ended.
- `color-regions.patch`: slicing stopped the program for a painted piece partly below the bed, without top or bottom layers.
- `triangle-selector.patch`: cutting or splitting a piece painted on a large face took minutes.
- `gcode-export.patch`: at the end of a slicing the moves were held twice, which is a gigabyte for a long print.
- `step-progress.patch`: the reading of a STEP file tells how far it is, stops at any time, and survives a broken file.
- `support-arches.patch`: some supports depended on the first slicing since the application started. Each slicing now starts afresh, and gives
  what a desktop that was just opened gives.
- `first-layer.patch`: so did the narrowing of the first layer, for objects with another closing radius.
- `gcode-processor.patch`: the pressure advance of a printer that never sets it was whatever the memory held.

## iPhone

`.github/workflows/ios.yml` builds the libraries, the engine (`slicer_engine.framework`) and the app on a Mac of GitHub, tries them on a
simulated iPhone, and makes `Lamelle-<version>.ipa` for a real one. It is started by hand. That file is not signed: the Apple account of the
person who installs it does it.

The view draws with OpenGL ES into the pictures that Flutter shows, and rests while the app is hidden: the system stops an app that uses the
graphics chip from there. The simulated iPhone cannot share these pictures, so it copies them: only a real iPhone tries that part.

## Upgrade ElegooSlicer

Change the commit in `scripts/fetch-engine.sh`, compare the versions in `deps/*.cmake` with `scripts/fetch-deps.sh`,
rebuild, and run the tests with `ELEGOO_SLICER` pointing at the same official version.
