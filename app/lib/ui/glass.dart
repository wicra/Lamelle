import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// The look « Verre noir »: slabs of smoked glass over the plate, pages of black metal, and polished steel for the button that matters.
class BlackGlass extends ThemeExtension<BlackGlass> {
  const BlackGlass();

  static bool of(BuildContext context) => Theme.of(context).extension<BlackGlass>() != null;

  /// How much light goes through the glass, then how much black is in it, on a panel and under a long text:
  /// white letters can be read even in front of a white object.
  static const light = .36, smoke = .32, deepSmoke = .52;

  /// The light on its face, from the top left to the bottom right.
  static const sheen = [Color(0x14FFFFFF), Color(0x0FFFFFFF), Color(0x08FFFFFF), Color(0x12FFFFFF)];

  static final ui.ImageFilter _blur = ui.ImageFilter.compose(
    outer: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12, tileMode: TileMode.mirror),
    inner: _through(light),
  );

  /// Darker, and with livelier colours.
  static ColorFilter _through(double light) {
    const weights = [.2126, .7152, .0722], colour = 1.6;
    double at(int row, int column) => light * (weights[column] * (1 - colour) + (row == column ? colour : 0));
    return ColorFilter.matrix([
      for (var row = 0; row < 3; row++) ...[at(row, 0), at(row, 1), at(row, 2), 0, 0],
      0, 0, 0, 1, 0, //
    ]);
  }

  @override
  BlackGlass copyWith() => this;

  @override
  BlackGlass lerp(BlackGlass? other, double t) => this;
}

/// A slab of glass. What is behind it shows through, blurred, and bends in its rounded edge.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, required this.radius, this.deep = false});

  final Widget child;
  final BorderRadius radius;

  /// For a sheet with much to read.
  final bool deep;

  @override
  Widget build(BuildContext context) {
    // Panels side by side look once at what is behind them all.
    final group = BackdropGroup.of(context)?.backdropKey;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: const [BoxShadow(color: Color(0x99000000), blurRadius: 18, blurStyle: BlurStyle.outer)],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          children: [
            Positioned.fill(
              child: BackdropFilter(filter: BlackGlass._blur, backdropGroupKey: group, child: const SizedBox.expand()),
            ),
            // Not on a sheet, which goes over texts: they would seem written twice.
            if (!deep)
              Positioned.fill(
                child: _Bend(radius: radius, group: group),
              ),
            CustomPaint(
              painter: _Slab(radius, deep ? BlackGlass.deepSmoke : BlackGlass.smoke),
              foregroundPainter: _Edge(radius),
              child: Material(type: MaterialType.transparency, child: child),
            ),
          ],
        ),
      ),
    );
  }
}

/// The smoke in the glass, and the light on its face.
class _Slab extends CustomPainter {
  const _Slab(this.radius, this.smoke);

  final BorderRadius radius;
  final double smoke;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size, shape = radius.toRRect(area);
    canvas
      ..drawRRect(shape, Paint()..color = Colors.black.withValues(alpha: smoke))
      ..drawRRect(
        shape,
        Paint()
          ..shader = const LinearGradient(begin: Alignment(-.5, -1), end: Alignment(.5, 1), colors: BlackGlass.sheen, stops: [0, .3, .7, 1]).createShader(area),
      );
  }

  @override
  bool shouldRepaint(_Slab old) => old.radius != radius || old.smoke != smoke;
}

/// Light caught by the edge, from the top left.
class _Edge extends CustomPainter {
  const _Edge(this.radius);

  final BorderRadius radius;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size, shape = radius.toRRect(area);
    void ring(double inset, double width, List<Color> colors) => canvas.drawRRect(
      shape.deflate(inset + width / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors, stops: const [0, .3, .72, 1]).createShader(area),
    );
    ring(0, 1, const [Color(0x99FFFFFF), Color(0x38FFFFFF), Color(0x1FFFFFFF), Color(0x66FFFFFF)]);
    ring(1, 2, const [Color(0x24FFFFFF), Color(0x0AFFFFFF), Color(0x00FFFFFF), Color(0x14FFFFFF)]);
  }

  @override
  bool shouldRepaint(_Edge old) => old.radius != radius;
}

/// The rounded edge of the glass shows what is a little further out, almost clear.
class _Bend extends LeafRenderObjectWidget {
  const _Bend({required this.radius, required this.group});

  final BorderRadius radius;
  final BackdropKey? group;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBend(radius, group);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) => (renderObject as _RenderBend).set(radius, group);
}

class _RenderBend extends RenderBox {
  _RenderBend(this._radius, this._group);

  BorderRadius _radius;
  BackdropKey? _group;

  void set(BorderRadius radius, BackdropKey? group) {
    if (radius == _radius && group == _group) return;
    _radius = radius;
    _group = group;
    markNeedsPaint();
  }

  /// Width of the edge, and how far out it looks.
  static const _width = 6.0, _further = 9.0;

  /// The edge gathers light.
  static final _light = BlackGlass._through(.62);

  final _clip = LayerHandle<ClipPathLayer>();
  final _filter = LayerHandle<BackdropFilterLayer>();

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.shortestSide < 4 * _width) return;
    final shape = _radius.toRRect(Offset.zero & size);
    final edge = Path()
      ..fillType = PathFillType.evenOdd
      ..addRRect(shape)
      ..addRRect(shape.deflate(_width));
    _clip.layer = context.pushClipPath(true, offset, Offset.zero & size, edge, (context, offset) {
      final middle = offset + size.center(Offset.zero);
      final sx = size.width / (size.width + 2 * _further), sy = size.height / (size.height + 2 * _further);
      final filter = ui.ImageFilter.compose(
        outer: ui.ImageFilter.matrix(
          Float64List.fromList([sx, 0, 0, 0, 0, sy, 0, 0, 0, 0, 1, 0, middle.dx * (1 - sx), middle.dy * (1 - sy), 0, 1]),
          filterQuality: FilterQuality.medium,
        ),
        inner: _light,
      );
      final layer = _filter.layer ??= BackdropFilterLayer();
      layer
        ..filter = filter
        ..backdropKey = _group;
      context.pushLayer(layer, (_, _) {}, Offset.zero);
    }, oldLayer: _clip.layer);
  }

  @override
  void dispose() {
    _clip.layer = null;
    _filter.layer = null;
    super.dispose();
  }
}

/// A page of black metal, with a little light across it.
class BlackMetal extends StatelessWidget {
  const BlackMetal({super.key, this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF1A1C20), Color(0xFF0E0F12), Color(0xFF070809)],
        stops: [0, .45, 1],
      ),
    ),
    child: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment(-1, -1),
          end: Alignment(1, .6),
          colors: [Color(0x00FFFFFF), Color(0x0FFFFFFF), Color(0x03FFFFFF), Color(0x0AFFFFFF), Color(0x00FFFFFF)],
          stops: [.12, .34, .46, .56, .78],
        ),
      ),
      child: child,
    ),
  );
}

/// Pages come and go as usual, on their sheet of metal.
class BlackMetalPages extends PageTransitionsBuilder {
  const BlackMetalPages(this.usual);

  final PageTransitionsBuilder usual;

  @override
  Duration get transitionDuration => usual.transitionDuration;

  @override
  Duration get reverseTransitionDuration => usual.reverseTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition => usual.delegatedTransition;

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) =>
      usual.buildTransitions(route, context, animation, secondaryAnimation, BlackMetal(child: child));
}

/// Polished steel, for the button of the next step. Those beside it stay as they are.
class PolishedSteel extends StatelessWidget {
  const PolishedSteel({super.key, required this.pressed, required this.child});

  final bool pressed;
  final Widget child;

  /// The sky above, the horizon, and the ground.
  static const colors = [Color(0xFFFAFBFC), Color(0xFFDFE2E7), Color(0xFFBCC1CA), Color(0xFFCFD3DA), Color(0xFFE9EBEF)];
  static const stops = [0.0, .42, .54, .74, 1.0];

  @override
  Widget build(BuildContext context) {
    // Only the colour of a button tells which kind it is.
    final paper = context.findAncestorWidgetOfExactType<Material>()?.color;
    if (paper != Theme.of(context).colorScheme.primary) return child;
    return Ink(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x8CFFFFFF)),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: pressed ? [for (final c in colors) Color.lerp(c, Colors.black, .14)!] : colors,
          stops: stops,
        ),
      ),
      child: child,
    );
  }
}
