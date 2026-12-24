import 'dart:typed_data';

import 'mesh.dart';

/// Port for the on-device slicing engine. The native engine plugs in here.
abstract interface class SlicingEngine {
  bool get available;

  /// Returns G-code for a model that is already oriented and resting on the bed.
  Future<Uint8List> slice(Triangles model, BuildVolume printer);
}

/// Placeholder until a native engine is compiled into the app. It never fakes a result.
class NoEngine implements SlicingEngine {
  const NoEngine();

  @override
  bool get available => false;

  @override
  Future<Uint8List> slice(Triangles model, BuildVolume printer) =>
      throw UnsupportedError('Le moteur de découpe n’est pas encore intégré.');
}
