# Slicer mobile (Flutter)

Runs entirely on the phone: no server, no account.

**Works:** import STL/OBJ, 3D preview, size / volume / open-mesh checks, orientation comparison, export of the oriented STL.

**Not yet:** slicing to G-code (needs a native engine behind `SlicingEngine` in `lib/engine.dart`), 3MF, printer control.

```bash
flutter pub get && flutter analyze && flutter test
flutter run            # on a connected phone
```
The `app` GitHub workflow builds a debug APK (artifact `slicer-apk`). iOS needs a Mac with Xcode and has not been built.

`lib/mesh.dart` mirrors the server's `src/analysis/mesh.ts`: change both together.
