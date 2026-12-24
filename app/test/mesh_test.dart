import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/main.dart';
import 'package:slicer_mobile/mesh.dart';

Triangles load(String name) => parseMesh(name, File('test/fixtures/$name').readAsBytesSync());

void main() {
  test('cube: same numbers as the server analysis', () {
    final a = analyze(load('cube-30mm.stl'));
    expect(a.triangleCount, 12);
    expect(a.volumeCm3, closeTo(27, 0.001));
    expect(a.openEdges, 0);
    expect(a.orientations.first.bedContactMm2, closeTo(900, 0.1));
    expect(a.orientations.first.supportCm3, closeTo(0, 0.001));
  });

  test('T shape: same numbers as the server, best orientation needs no support', () {
    final a = analyze(load('tshape.stl'));
    final asIs = a.orientations.first;
    expect(asIs.height, closeTo(38, 0.01));
    expect(asIs.overhangMm2, closeTo(400, 0.1));
    expect(asIs.supportCm3, closeTo(12, 0.001));
    final best = a.best(printers.first)!;
    expect(best.turn, Turn.xPlus);
    expect(best.height, closeTo(10, 0.01));
    expect(a.best(const BuildVolume('tiny', 5, 5, 5)), isNull);
  });

  test('export then re-read keeps the oriented geometry', () {
    final turned = orient(load('tshape.stl'), Turn.xPlus);
    final again = parseMesh('x.stl', toBinaryStl(turned));
    expect(again.length, turned.length);
    expect(analyze(again).orientations.first.height, closeTo(10, 0.01));
  });

  test('OBJ quads are triangulated; bad input is rejected', () {
    final obj = 'v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf 1 2 3 4\n';
    expect(parseMesh('q.obj', Uint8List.fromList(obj.codeUnits)).length, 18);
    expect(() => parseMesh('a.stl', Uint8List.fromList([1, 2, 3])), throwsFormatException);
    expect(() => parseMesh('a.obj', Uint8List.fromList('f 1 2 3'.codeUnits)), throwsFormatException);
    expect(() => parseMesh('a.3mf', Uint8List(0)), throwsFormatException);
  });
}
