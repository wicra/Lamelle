# Strate: a slicer on the phone

A complete slicer for Elegoo printers that runs entirely on the phone: no server, no account, nothing sent to the
Internet. It uses ElegooSlicer's own engine ([`../engine`](../engine/README.md)), so it produces the same G-code.
Independent application, not affiliated with ELEGOO. AGPL-3.0.

**Does:**

- Import STL / STEP / 3MF (one plate or all) / OBJ / AMF / SVG, also with "Open with", sharing and zip archives.
- Best settings: compares postures and profiles by really slicing them, with fewer supports in mind.
- Several plates in a project, as on the desktop: each with its surface, printing order and spiral mode, all sliced in one go.
- Several objects and copies: move, turn, resize, lay flat, arrange, orient, repair, simplify, split, merge, cut with connectors.
- Raised or carved text, parts and modifiers, painted supports, seam, colours and rough surface, brim ears, variable layers.
- Every setting of the desktop with search, for the plate, one object, or between two heights of it. User profiles, shared with the desktop.
- Up to 16 filaments, purge volumes, test prints to calibrate one (temperature, flow, pressure advance, retraction, maximum flow).
- Layer preview with G-code; pause, filament change or G-code at a layer. 3MF projects, G-code export.
- Sending and following a print on the local network (Centauri 2, Centauri Carbon 2, Klipper/Moonraker) or from anywhere through Home
  Assistant; choice of the tray of each filament, camera, light and speed of the printer.
- Slicing with the screen off, light and dark themes, tablets.

**Does not:** the first Centauri Carbon over the network, iOS (needs a Mac to build).

**Checked how far:** the links to the printer are tested against stand-ins (`test/fake_*.dart`), and were tried by hand against
the simulated Centauri Carbon 2 of [elegoo-homeassistant](https://github.com/danielcherubini/elegoo-homeassistant), directly and
through a real Home Assistant. No print was started on a real printer yet.

## Get the APK

From the releases of the repository, or from the artifact `slicer-apk` of the `app` workflow for the last commit (arm64, Android 9
or later). The workflow also runs the app on an emulated phone: artifact `emulator` has the pictures and the log.

## Develop on Linux

The app also runs as a Linux desktop window, which is the quickest way to work on it.

```bash
# 1. The engine, see ../engine/README.md. pack-resources.sh also writes resources.zip next to its output:
cp $HOME/engine-work/resources.zip assets/engine/
# 2. The app
export SLICER_ENGINE_LIB=$HOME/engine-work/engine/libslicer_engine.so
flutter run -d linux
flutter analyze && flutter test          # with SLICER_ENGINE_LIB: also the whole app, with real slicing
SCREENSHOTS=/tmp/shots flutter test test/app   # keeps pictures of the screens
```

Format with `dart format lib test integration_test test_driver` (160 columns, set in `analysis_options.yaml`).

For Android, put the libraries of the CI (`engine-arm64-v8a`, `engine-x86_64`) in
`android/app/src/main/jniLibs/<abi>/libslicer_engine.so`, then `flutter run`.

## Layout

| Path | Role |
|---|---|
| `lib/engine/` | `native.dart` binds the C API, `engine.dart` runs the heavy calls in one background isolate, `models.dart` types the answers. |
| `lib/state/studio.dart` | State of the app: plate, presets, slicing, projects. Every action goes through `run` / `edit`. |
| `lib/state/` | `plates.dart` (the plates of the project), `intake.dart` (files given to the app), `advisor.dart` (best settings), `settings.dart` (one preset or object), `cut.dart`, `heights.dart`, `ears.dart` (tools on an object), `calibration.dart` (test prints), `preview_model.dart` (layers), `printers.dart` (saved printers), `watch.dart` (the printer followed live). |
| `lib/ui/` | Screens. `home.dart` is the plate; `plate_view.dart` turns fingers into camera, moves and paint. |
| `lib/printer/` | `PrinterLink` port, with `centauri2.dart` (MQTT + HTTP), `moonraker.dart` and `home_assistant.dart` (Elegoo integration, needs its actions `upload_gcode` and `start_print`). |
| `lib/platform.dart` | `Device` port: files, sharing, texture, notification. Android side in `MainActivity.kt`, channel `slicer/device`. |
| `test/support.dart` | `Phone`: drives the whole app in a test. |

`test/app/monkey_test.dart` touches the app at random: `MONKEY=<seed>` changes the touches, `MONKEY_SECONDS` their duration.
`test/app/access_test.dart` checks the size and the name of what can be touched, and the contrast of texts.

`assets/licenses/` has the licences of the components of the engine; `index.json` names them. Keep it in step with
`../engine/scripts/fetch-deps.sh`.

## Signing

An APK only updates one signed with the same key. The workflow takes it from the secret `SIGNING_KEY` (a keystore in base64, alias
`androiddebugkey`, password `android`), or else makes one and keeps it in its cache, which GitHub empties after a week without a build:
the app must then be uninstalled before the next version. The applicationId is in `android/app/build.gradle.kts`.

Keys of printers and of Home Assistant are in `printers.json`, apart from the other preferences and out of the backups of Android.
