# AGENTS.md: guide for AI coding agents

Strate: a slicer for Elegoo printers that works entirely on the phone, without a server.

- `engine/` is ElegooSlicer's libslic3r without its windows, plus the 3D view, behind a small C API. Read `engine/README.md`.
  Never modify the upstream sources: patch the copies (`engine/patches/`). `SameAsDesktop` in `engine/test/test_engine.py`
  must keep every G-code command identical to the desktop.
- `app/` is Flutter. Read `app/README.md`. Check with `cd app && flutter analyze && flutter test` (set `SLICER_ENGINE_LIB` to
  also run the whole app with the real engine). Format with `dart format lib test integration_test test_driver`.
- Platform code sits behind `Device` (`app/lib/platform.dart`) and `PrinterLink` (`app/lib/printer/link.dart`). A new method of
  the channel `slicer/device` needs its Kotlin side in `MainActivity.kt`.
- The interface is in French; names of settings come from the translations of ElegooSlicer.
- No generated file and no key in git: `resources.zip`, `jniLibs/` and the APK come from the CI.
- Tests never talk to a real printer or a real Home Assistant: use `app/test/fake_*.dart`.
- To publish: raise the version in `app/pubspec.yaml`, describe it in `CHANGELOG.md`, push on `main`. The workflow `app` does the rest
  once the app has passed its test on an emulated phone.
