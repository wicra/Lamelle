# Lamelle: a slicer on the phone

A complete slicer for Elegoo printers that runs entirely on the phone: no server, no account, nothing sent to the
Internet. It uses ElegooSlicer's own engine ([`../engine`](../engine/README.md)), so it produces the same G-code.
Independent application, not affiliated with ELEGOO. AGPL-3.0.

**Does:**

- Import STL / STEP / 3MF (one plate or all) / OBJ / AMF / SVG, also with "Open with", sharing and zip archives. An existing G-code
  opens too: its layers, its time and its filaments, then it goes to the printer.
- Best settings: compares postures and profiles by really slicing them, with fewer supports in mind.
- Several plates in a project, as on the desktop: each with its surface, printing order and spiral mode, all sliced in one go.
- Several objects and copies: move, turn, resize, lay flat, arrange, orient, repair, simplify, split, merge, cut with connectors.
  Turned, moved and sized by finger, with handles that stop by themselves where a face lies flat.
- Raised or carved text, parts and modifiers, painted supports, seam, colours and rough surface, brim ears, variable layers.
- Every setting of the desktop with search, for the plate, one object, or between two heights of it. User profiles, shared with the desktop.
- Up to 16 filaments, purge volumes, test prints to calibrate one (temperature, flow, pressure advance, retraction, maximum flow)
  or the printer (vibrations, corners, speeds that leave ripples).
- Layer preview with G-code; pause, filament change or G-code at a layer. 3MF projects, G-code export.
- Sending and following a print on the local network (Centauri 2, Centauri Carbon 2, Klipper/Moonraker) or from anywhere through Home
  Assistant; choice of the tray of each filament, camera, light and speed of the printer. On a Centauri 2 also its heat, fans, moves,
  spools, calibrations, files, past prints and their videos.
- Slicing with the screen off, tablets, and four looks: that of the phone, light, dark, or black glass over the plate.

**Does not:** the first Centauri Carbon over the network, the iPhone yet (it slices on a simulated one, see `../engine/README.md`).

**Checked how far:** the links to the printer are tested against stand-ins (`test/fake_*.dart`), and were tried by hand against
the simulated Centauri Carbon 2 of [elegoo-homeassistant](https://github.com/danielcherubini/elegoo-homeassistant), directly and
through a real Home Assistant. On a real Centauri 2, a G-code of this engine was sent and started through Home Assistant; the app itself was not
used for that yet.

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

Format with `dart format lib test integration_test` (160 columns, set in `analysis_options.yaml`).

For Android, put the libraries of the CI (`engine-arm64-v8a`, `engine-x86_64`) in
`android/app/src/main/jniLibs/<abi>/libslicer_engine.so`, then `flutter run`.

## Layout

| Path | Role |
|---|---|
| `lib/engine/` | `native.dart` binds the C API, `engine.dart` runs the heavy calls in one background isolate, `models.dart` types the answers. |
| `lib/state/studio.dart` | State of the app: plate, presets, slicing, projects. Every action goes through `run` / `edit`. |
| `lib/state/` | `handles.dart` (what the finger holds on an object), `troubles.dart` (why the app stopped, and the ticket that tells it), `plates.dart` (the plates of the project), `intake.dart` (files given to the app), `advisor.dart` (best settings), `settings.dart` (one preset or object), `cut.dart`, `heights.dart`, `ears.dart` (tools on an object), `calibration.dart` (test prints), `preview_model.dart` (layers), `printers.dart` (saved printers), `watch.dart` (the printer followed live), `updates.dart` (the next version of the app). |
| `lib/ui/` | Screens. `home.dart` is the plate; `plate_view.dart` turns fingers into camera, moves and paint. `theme.dart` has the colours of each look, `glass.dart` what « Verre noir » is made of; those of the 3D view are in `engine/src/view/look.hpp`. |
| `lib/printer/` | `PrinterLink` port, and those of `control.dart` for what a printer lets be driven by hand (heat, fans, moves, spools, files…), with `centauri2.dart` (MQTT + HTTP; what it says is worded in `centauri2_words.dart`), `moonraker.dart` and `home_assistant.dart` (Elegoo integration, needs its actions `upload_gcode` and `start_print`). |
| `lib/platform.dart` | `Device` port: files, sharing, texture, notification, installation. Channel `slicer/device`: `MainActivity.kt` on Android, `Phone.swift` on the iPhone, with the same names. |
| `test/support.dart` | `Phone`: drives the whole app in a test. |

`test/app/monkey_test.dart` touches the app at random: `MONKEY=<seed>` changes the touches, `MONKEY_SECONDS` their duration.
`test/app/access_test.dart` checks the size and the name of what can be touched, and the contrast of texts.

On an emulated phone, `integration_test/run.sh` runs `app_test.dart` (inside a debug app: `inside.py` follows it), then
`release.py`, `update.py` and `heavy.py`, which touch the app that people install as a finger would. The last one opens an object of 200,000 triangles and
fails when the main thread is held, which is what freezes a phone. In the CI, that is the job `phone`.
When only that job must run again, with another version of these scripts, start the workflow `app` by hand and give it the number
of the former run: it takes what that run built, and publishes it if all goes well.

`assets/licenses/` has the licences of the components of the engine; `index.json` names them. Keep it in step with
`../engine/scripts/fetch-deps.sh`.

## Updates

The app looks for its next version in the releases of the repository, see `lib/state/updates.dart` (what happens and when),
`lib/update/source.dart` (GitHub, behind the port `UpdateSource`) and `Updater.kt` (the installation). A release is made by
`.github/workflows/app.yml` when `CHANGELOG.md` has a chapter for the version of `pubspec.yaml`: that chapter is what the app shows.
`integration_test/update.py` makes the app replace itself on an emulated phone.

If the repository is private, the app needs a GitHub token that may read its contents, typed by the user. It is kept in
`updates.json`, which may also name another server for the tests.

## Signature

Android only updates an app with a file signed by the same key, whose fingerprint is in `android/app/certificate.sha256`: the workflow
stops if it would use another one. The key is a keystore (alias `androiddebugkey`, password `android`) that the workflow takes, in
base64, from the secret `SIGNING_KEY`. `.github/workflows/keep.yml` checks it every three days. If it is ever lost, everyone has to
uninstall the app before the next version: its owner keeps a copy out of GitHub. It happened once, before 0.15.0: that key was only in
the cache of the workflows, which drops the oldest past 10 GB.

The applicationId is in `android/app/build.gradle.kts`.

Keys of printers and of Home Assistant are in `printers.json`, apart from the other preferences and out of the backups of Android.
