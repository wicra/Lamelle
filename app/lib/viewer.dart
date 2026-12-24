import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'mesh.dart';

/// Software-rendered preview: drag to turn, pinch to zoom.
class MeshViewer extends StatefulWidget {
  const MeshViewer({super.key, required this.triangles});
  final Triangles triangles;

  @override
  State<MeshViewer> createState() => _MeshViewerState();
}

class _MeshViewerState extends State<MeshViewer> {
  double yaw = -0.6, pitch = 1.1, zoom = 1, startZoom = 1;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onScaleStart: (_) => startZoom = zoom,
    onScaleUpdate: (d) => setState(() {
      yaw += d.focalPointDelta.dx * 0.01;
      pitch = (pitch - d.focalPointDelta.dy * 0.01).clamp(0.0, math.pi);
      zoom = (startZoom * d.scale).clamp(0.3, 5.0);
    }),
    child: ClipRect(
      child: CustomPaint(
        size: Size.infinite,
        painter: _MeshPainter(widget.triangles, yaw, pitch, zoom, Theme.of(context).colorScheme.primary),
      ),
    ),
  );
}

class _MeshPainter extends CustomPainter {
  _MeshPainter(this.tris, this.yaw, this.pitch, this.zoom, this.color);
  final Triangles tris;
  final double yaw, pitch, zoom;
  final Color color;

  /// Above this, only every n-th triangle is drawn to stay fluid.
  static const maxDrawn = 40000;

  @override
  void paint(Canvas canvas, Size size) {
    final count = tris.length ~/ 9;
    if (count == 0) return;
    final step = (count / maxDrawn).ceil();
    var minZ = double.infinity, maxZ = -double.infinity, radius = 1.0;
    for (var i = 0; i < tris.length; i += 3) {
      minZ = math.min(minZ, tris[i + 2]);
      maxZ = math.max(maxZ, tris[i + 2]);
    }
    final midZ = (minZ + maxZ) / 2;
    for (var i = 0; i < tris.length; i += 3) {
      final z = tris[i + 2] - midZ;
      radius = math.max(radius, math.sqrt(tris[i] * tris[i] + tris[i + 1] * tris[i + 1] + z * z));
    }
    final scale = size.shortestSide * 0.45 * zoom / radius;
    final cy = math.cos(yaw), sy = math.sin(yaw), cp = math.cos(pitch), sp = math.sin(pitch);

    final faces = <(double, List<Offset>, Color)>[];
    for (var t = 0; t < count; t += step) {
      final points = <Offset>[];
      final v = <(double, double, double)>[];
      for (var k = 0; k < 3; k++) {
        final i = t * 9 + k * 3;
        final x = tris[i] * cy - tris[i + 1] * sy;
        final y = tris[i] * sy + tris[i + 1] * cy;
        final z = tris[i + 2] - midZ;
        final up = y * cp + z * sp; // screen vertical
        final depth = -y * sp + z * cp; // towards the viewer
        v.add((x, up, depth));
        points.add(Offset(size.width / 2 + x * scale, size.height / 2 - up * scale));
      }
      final ux = v[1].$1 - v[0].$1, uy = v[1].$2 - v[0].$2, uz = v[1].$3 - v[0].$3;
      final wx = v[2].$1 - v[0].$1, wy = v[2].$2 - v[0].$2, wz = v[2].$3 - v[0].$3;
      final nx = uy * wz - uz * wy, ny = uz * wx - ux * wz, nz = ux * wy - uy * wx;
      final len = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (len == 0) continue;
      final light = 0.35 + 0.65 * (nz / len).abs();
      faces.add((v[0].$3 + v[1].$3 + v[2].$3, points, Color.lerp(Colors.black, color, light)!));
    }
    faces.sort((a, b) => a.$1.compareTo(b.$1)); // painter's algorithm: far first

    final positions = <Offset>[for (final f in faces) ...f.$2];
    final colors = <Color>[
      for (final f in faces) ...[f.$3, f.$3, f.$3],
    ];
    canvas.drawVertices(ui.Vertices(VertexMode.triangles, positions, colors: colors), BlendMode.dst, Paint());
  }

  @override
  bool shouldRepaint(_MeshPainter old) =>
      old.tris != tris || old.yaw != yaw || old.pitch != pitch || old.zoom != zoom || old.color != color;
}
