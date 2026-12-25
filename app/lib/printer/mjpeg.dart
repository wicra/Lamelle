import 'dart:async';
import 'dart:typed_data';

/// Cuts the endless answer of a camera ("multipart/x-mixed-replace") into its JPEG pictures.
Stream<Uint8List> jpegsOf(Stream<List<int>> bytes) async* {
  const largest = 8 * 1024 * 1024;
  var rest = Uint8List(0);
  await for (final piece in bytes) {
    rest = Uint8List(rest.length + piece.length)
      ..setAll(0, rest)
      ..setAll(rest.length, piece);
    while (true) {
      final start = _find(rest, 0xD8, 0);
      if (start < 0) {
        // The last byte may be the first half of the mark.
        if (rest.length > 1) rest = Uint8List.sublistView(rest, rest.length - 1);
        break;
      }
      final end = _find(rest, 0xD9, start + 2);
      if (end < 0) {
        if (rest.length > largest) throw const FormatException('Not a camera');
        break;
      }
      yield Uint8List.fromList(Uint8List.sublistView(rest, start, end + 2));
      rest = Uint8List.sublistView(rest, end + 2);
    }
  }
}

/// Where the mark FF [code] is, or -1.
int _find(Uint8List data, int code, int from) {
  for (var i = from; i + 1 < data.length; i++) {
    if (data[i] == 0xFF && data[i + 1] == code) return i;
  }
  return -1;
}
