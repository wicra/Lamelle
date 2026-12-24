/// On-device mesh parsing and orientation analysis (same rules as the server's src/analysis/mesh.ts).
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Triangle soup: 9 values per triangle.
typedef Triangles = Float64List;

Triangles parseMesh(String filename, Uint8List bytes) {
  final name = filename.toLowerCase();
  final Triangles tris;
  if (name.endsWith('.stl')) {
    tris = _parseStl(bytes);
  } else if (name.endsWith('.obj')) {
    tris = _parseObj(utf8.decode(bytes, allowMalformed: true));
  } else {
    throw const FormatException('Format non géré : choisis un fichier .stl ou .obj.');
  }
  if (tris.any((v) => !v.isFinite)) {
    throw const FormatException('Le modèle contient des coordonnées invalides.');
  }
  return tris;
}

Triangles _parseStl(Uint8List bytes) {
  if (bytes.length >= 84) {
    final data = ByteData.sublistView(bytes);
    final n = data.getUint32(80, Endian.little);
    if (n > 0 && 84 + 50 * n == bytes.length) {
      final out = Float64List(n * 9);
      for (var i = 0; i < n; i++) {
        final o = 84 + i * 50 + 12; // skip the normal
        for (var k = 0; k < 9; k++) {
          out[i * 9 + k] = data.getFloat32(o + k * 4, Endian.little);
        }
      }
      return out;
    }
  }
  final text = utf8.decode(bytes, allowMalformed: true);
  final nums = <double>[];
  for (final m in RegExp(r'vertex\s+(\S+)\s+(\S+)\s+(\S+)').allMatches(text)) {
    for (var g = 1; g <= 3; g++) {
      nums.add(double.tryParse(m.group(g)!) ?? double.nan);
    }
  }
  if (nums.isEmpty || nums.length % 9 != 0) {
    throw const FormatException('Ce fichier n’est pas un STL valide.');
  }
  return Float64List.fromList(nums);
}

Triangles _parseObj(String text) {
  final vertices = <List<double>>[];
  final out = <double>[];
  for (final line in const LineSplitter().convert(text)) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.first == 'v' && parts.length >= 4) {
      vertices.add([for (var i = 1; i <= 3; i++) double.tryParse(parts[i]) ?? double.nan]);
    } else if (parts.first == 'f') {
      final idx = <int>[];
      for (final p in parts.skip(1)) {
        final raw = int.tryParse(p.split('/').first);
        final i = raw == null ? -1 : (raw < 0 ? vertices.length + raw : raw - 1);
        if (i < 0 || i >= vertices.length) {
          throw const FormatException('OBJ invalide : face sans sommet correspondant.');
        }
        idx.add(i);
      }
      for (var k = 1; k + 1 < idx.length; k++) {
        for (final i in [idx[0], idx[k], idx[k + 1]]) {
          out.addAll(vertices[i]);
        }
      }
    }
  }
  if (out.isEmpty) throw const FormatException('Cet OBJ ne contient aucune face.');
  return Float64List.fromList(out);
}

/// Axis-aligned orientations, identified like the server does.
enum Turn {
  asIs('Telle quelle'),
  flip('Retournée'),
  xPlus('Basculée +90° en X'),
  xMinus('Basculée −90° en X'),
  yPlus('Basculée +90° en Y'),
  yMinus('Basculée −90° en Y');

  const Turn(this.label);
  final String label;

  (double, double, double) apply(double x, double y, double z) => switch (this) {
    Turn.asIs => (x, y, z),
    Turn.flip => (x, -y, -z),
    Turn.xPlus => (x, -z, y),
    Turn.xMinus => (x, z, -y),
    Turn.yPlus => (z, y, -x),
    Turn.yMinus => (-z, y, x),
  };
}

/// Rotated copy, centred on X/Y and resting on the bed (z = 0).
Triangles orient(Triangles tris, Turn turn) {
  final out = Float64List(tris.length);
  var minX = double.infinity, maxX = -double.infinity;
  var minY = double.infinity, maxY = -double.infinity;
  var minZ = double.infinity;
  for (var i = 0; i < tris.length; i += 3) {
    final (x, y, z) = turn.apply(tris[i], tris[i + 1], tris[i + 2]);
    out[i] = x;
    out[i + 1] = y;
    out[i + 2] = z;
    minX = math.min(minX, x);
    maxX = math.max(maxX, x);
    minY = math.min(minY, y);
    maxY = math.max(maxY, y);
    minZ = math.min(minZ, z);
  }
  final cx = (minX + maxX) / 2, cy = (minY + maxY) / 2;
  for (var i = 0; i < out.length; i += 3) {
    out[i] -= cx;
    out[i + 1] -= cy;
    out[i + 2] -= minZ;
  }
  return out;
}

class OrientationInfo {
  const OrientationInfo({
    required this.turn,
    required this.width,
    required this.depth,
    required this.height,
    required this.bedContactMm2,
    required this.overhangMm2,
    required this.supportCm3,
  });
  final Turn turn;
  final double width, depth, height;
  final double bedContactMm2, overhangMm2;

  /// Upper-bound estimate, only meant to rank orientations.
  final double supportCm3;

  bool fits(BuildVolume v) => width <= v.x && depth <= v.y && height <= v.z;
}

class BuildVolume {
  const BuildVolume(this.name, this.x, this.y, this.z);
  final String name;
  final double x, y, z;
}

class Analysis {
  const Analysis({
    required this.triangleCount,
    required this.volumeCm3,
    required this.openEdges,
    required this.orientations,
  });
  final int triangleCount;
  final double volumeCm3;

  /// null when the check was skipped (very large mesh).
  final int? openEdges;
  final List<OrientationInfo> orientations;

  /// Least support first, then lowest, then largest bed contact. null if nothing fits.
  OrientationInfo? best(BuildVolume v) {
    final fitting = orientations.where((o) => o.fits(v)).toList();
    if (fitting.isEmpty) return null;
    fitting.sort((a, b) {
      var c = a.supportCm3.compareTo(b.supportCm3);
      if (c != 0) return c;
      c = a.height.compareTo(b.height);
      return c != 0 ? c : b.bedContactMm2.compareTo(a.bedContactMm2);
    });
    return fitting.first;
  }
}

Analysis analyze(Triangles tris) {
  var volume = 0.0;
  for (var o = 0; o < tris.length; o += 9) {
    final ax = tris[o], ay = tris[o + 1], az = tris[o + 2];
    final bx = tris[o + 3], by = tris[o + 4], bz = tris[o + 5];
    final cx = tris[o + 6], cy = tris[o + 7], cz = tris[o + 8];
    volume += (ax * (by * cz - bz * cy) - ay * (bx * cz - bz * cx) + az * (bx * cy - by * cx)) / 6;
  }
  return Analysis(
    triangleCount: tris.length ~/ 9,
    volumeCm3: volume.abs() / 1000,
    openEdges: _openEdges(tris),
    orientations: [for (final t in Turn.values) _inspect(tris, t)],
  );
}

int? _openEdges(Triangles tris) {
  if (tris.length ~/ 9 > 400000) return null;
  final ids = <(int, int, int), int>{};
  int vertex(int i) => ids.putIfAbsent((
    (tris[i] * 1e4).round(),
    (tris[i + 1] * 1e4).round(),
    (tris[i + 2] * 1e4).round(),
  ), () => ids.length);
  final edges = <int, int>{};
  void add(int p, int q) {
    final key = p < q ? p * 0x100000000 + q : q * 0x100000000 + p;
    edges[key] = (edges[key] ?? 0) + 1;
  }

  for (var o = 0; o < tris.length; o += 9) {
    final a = vertex(o), b = vertex(o + 3), c = vertex(o + 6);
    add(a, b);
    add(b, c);
    add(c, a);
  }
  return edges.values.where((n) => n != 2).length;
}

OrientationInfo _inspect(Triangles source, Turn turn) {
  final t = orient(source, turn); // z = 0 is the bed
  var minX = double.infinity, maxX = -double.infinity;
  var minY = double.infinity, maxY = -double.infinity;
  var height = 0.0;
  var contact = 0.0, overhang = 0.0, support = 0.0;
  for (var i = 0; i < t.length; i += 3) {
    minX = math.min(minX, t[i]);
    maxX = math.max(maxX, t[i]);
    minY = math.min(minY, t[i + 1]);
    maxY = math.max(maxY, t[i + 1]);
    height = math.max(height, t[i + 2]);
  }
  for (var o = 0; o < t.length; o += 9) {
    final ux = t[o + 3] - t[o], uy = t[o + 4] - t[o + 1], uz = t[o + 5] - t[o + 2];
    final vx = t[o + 6] - t[o], vy = t[o + 7] - t[o + 1], vz = t[o + 8] - t[o + 2];
    final nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
    final len = math.sqrt(nx * nx + ny * ny + nz * nz);
    if (len == 0) continue;
    final down = nz / len;
    if (down >= -math.sqrt1_2) continue; // less steep than 45°
    final area = len / 2;
    final z0 = t[o + 2], z1 = t[o + 5], z2 = t[o + 8];
    if (down < -0.98 && math.max(z0, math.max(z1, z2)) < 0.2) {
      contact += area;
    } else {
      overhang += area;
      support += area * down.abs() * (z0 + z1 + z2) / 3;
    }
  }
  return OrientationInfo(
    turn: turn,
    width: maxX - minX,
    depth: maxY - minY,
    height: height,
    bedContactMm2: contact,
    overhangMm2: overhang,
    supportCm3: support / 1000,
  );
}

Uint8List toBinaryStl(Triangles tris) {
  final n = tris.length ~/ 9;
  final bytes = Uint8List(84 + 50 * n);
  final data = ByteData.sublistView(bytes)..setUint32(80, n, Endian.little);
  for (var i = 0; i < n; i++) {
    for (var k = 0; k < 9; k++) {
      // the normal stays zero: slicers recompute it from the vertex order
      data.setFloat32(84 + i * 50 + 12 + k * 4, tris[i * 9 + k], Endian.little);
    }
  }
  return bytes;
}
