import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../state/studio.dart';

/// The 3D view with its gestures.
///
/// One finger turns around, or moves what is selected, or turns it by its handles, or paints. Two fingers slide and zoom.
/// A tap selects, a long press adds to the selection, a double tap frames.
class PlateView extends StatefulWidget {
  const PlateView({super.key, required this.studio});

  final Studio studio;

  /// Big screens gain nothing visible beyond this, and the GPU keeps cool.
  static const _maxSide = 2200.0;

  /// Pixels of the picture in a logical pixel, for a view of this [size].
  static double scaleOf(Size size, double ratio) => math.min(ratio, _maxSide / size.longestSide);

  @override
  State<PlateView> createState() => _PlateViewState();
}

enum _Action { waiting, handle, orbit, drag, slide, paint, camera, done }

class _PlateViewState extends State<PlateView> with SingleTickerProviderStateMixin {
  Studio get studio => widget.studio;
  EngineView get view => studio.view;

  // ---- Picture

  Size _size = Size.zero;
  int _width = 0, _height = 0;
  double _scale = 1;
  int? _texture;
  bool _asked = false;
  Ticker? _ticker;
  ui.Image? _image;
  int _shown = -1;
  bool _decoding = false;

  void _resize(Size size, double ratio) {
    if (size.isEmpty) return;
    final scale = PlateView.scaleOf(size, ratio);
    final width = (size.width * scale).round(), height = (size.height * scale).round();
    _size = size;
    _scale = scale;
    if (width == _width && height == _height) return;
    _width = width;
    _height = height;
    view.resize(width, height);
    if (!_asked) {
      _asked = true;
      studio.device.createTexture(view.address, width, height).then((id) {
        if (!mounted) return;
        setState(() => _texture = id);
        if (id == null) _ticker = createTicker(_readBack)..start();
      });
    } else if (_texture != null) {
      unawaited(studio.device.resizeTexture(width, height));
    }
  }

  void _readBack(Duration _) {
    if (_decoding || view.revision == _shown) return;
    final revision = view.revision;
    final width = _width, height = _height;
    final pixels = view.read(width, height);
    if (pixels == null) return;
    _decoding = true;
    ui.decodeImageFromPixels(pixels, width, height, ui.PixelFormat.rgba8888, (image) {
      _decoding = false;
      _shown = revision;
      if (!mounted) return image.dispose();
      setState(() {
        _image?.dispose();
        _image = image;
      });
    });
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _hold?.cancel();
    _image?.dispose();
    if (_texture != null) unawaited(studio.device.releaseTexture());
    super.dispose();
  }

  // ---- Fingers

  final _fingers = <int, Offset>{};
  _Action _action = _Action.done;
  Offset _start = Offset.zero, _last = Offset.zero;
  Timer? _hold;
  Hit? _hit;
  (double, double)? _dragFrom;
  (double, double) _dragBy = (0, 0);
  DateTime _lastTap = DateTime(0);
  Offset _lastTapAt = Offset.zero;
  double _spread = 0;
  Offset _middle = Offset.zero;

  bool get _editable => studio.stage == Stage.prepare && !studio.slicing;
  bool get _assembled => studio.stage == Stage.assembly && !studio.slicing;

  void _down(PointerDownEvent event) {
    _fingers[event.pointer] = event.localPosition;
    if (_fingers.length == 1) {
      _start = _last = event.localPosition;
      _action = _Action.waiting;
      // Another object may be behind a handle: which one the finger wants is known when it moves, or does not.
      if ((_editable || _assembled) && studio.handles.take(_start.dx * _scale, _start.dy * _scale)) unawaited(HapticFeedback.selectionClick());
      _hit = _editable || _assembled ? view.pick(_start.dx * _scale, _start.dy * _scale) : null;
      _hold?.cancel();
      _hold = Timer(const Duration(milliseconds: 450), _held);
    } else {
      _hold?.cancel();
      studio.handles.cancel(); // two fingers look around, whatever the first one was doing
      _finish();
      _action = _Action.camera;
      _pinch();
    }
  }

  void _pinch() {
    final points = _fingers.values.take(2).toList();
    _middle = (points[0] + points[1]) / 2;
    _spread = (points[0] - points[1]).distance;
  }

  void _move(PointerMoveEvent event) {
    if (!_fingers.containsKey(event.pointer)) return;
    _fingers[event.pointer] = event.localPosition;
    if (_action == _Action.camera) {
      if (_fingers.length < 2) return;
      final middle = _middle, spread = _spread;
      _pinch();
      final by = (_middle - middle) * _scale;
      view.gesture(Gesture.pan, by.dx, by.dy);
      if (spread > 1 && _spread > 1) view.gesture(Gesture.zoom, _spread / spread, _middle.dx * _scale, _middle.dy * _scale);
      return;
    }
    final at = event.localPosition;
    if (_action == _Action.waiting) {
      if ((at - _start).distance < (event.kind == PointerDeviceKind.mouse || studio.handles.held.value != null ? 3 : 9)) return;
      _hold?.cancel();
      _begin();
    }
    switch (_action) {
      case _Action.handle:
        if (studio.handles.move(at.dx * _scale, at.dy * _scale)) unawaited(HapticFeedback.selectionClick());
      case _Action.orbit:
        final by = (at - _last) * _scale;
        // The same movement of the finger turns as much on every screen.
        view.gesture(Gesture.orbit, by.dx / _scale, by.dy / _scale);
      case _Action.drag:
        final to = view.onPlane(at.dx * _scale, at.dy * _scale, _hit!.point[2]);
        if (to != null) {
          _dragBy = (to.$1 - _dragFrom!.$1, to.$2 - _dragFrom!.$2);
          view.drag(_dragBy.$1, _dragBy.$2);
        }
      case _Action.slide:
        studio.emboss.slide(at.dx * _scale, at.dy * _scale);
      case _Action.paint:
        view.paint(1, at.dx * _scale, at.dy * _scale);
      case _:
    }
    _last = at;
  }

  void _begin() {
    final x = _start.dx * _scale, y = _start.dy * _scale;
    final hit = _hit;
    if (studio.handles.held.value != null) {
      _action = _Action.handle;
      FocusManager.instance.primaryFocus?.unfocus();
    } else if (studio.painting != null) {
      _action = hit != null && view.paint(0, x, y) ? _Action.paint : _Action.orbit;
    } else if (_assembled) {
      _action = hit != null && _inHand(hit) && studio.assembly.grip == Grip.move ? _pull(x, y, hit) : _Action.orbit;
    } else if (hit != null && _onSurface(hit) && studio.emboss.hold(hit, x, y)) {
      _action = _Action.slide;
    } else if (hit != null && _inHand(hit) && (studio.tool == Tool.none || studio.tool == Tool.move || studio.tool == Tool.text && studio.emboss.alone)) {
      _action = _pull(x, y, hit);
    } else {
      _action = _Action.orbit;
    }
  }

  _Action _pull(double x, double y, Hit hit) {
    _dragFrom = view.onPlane(x, y, hit.point[2]);
    _dragBy = (0, 0);
    return _dragFrom == null ? _Action.orbit : _Action.drag;
  }

  /// What the finger may move: the selected objects, or the part being worked on.
  bool _inHand(Hit hit) => _assembled
      ? studio.assembly.chosen?.instance == hit.instance
      : studio.selection.contains(hit.instance) && (studio.part == null || studio.part!.id == hit.volume);

  /// A text or a drawing, which stays on its object: with its tool, or as the part being worked on.
  bool _onSurface(Hit hit) => _inHand(hit) && (studio.tool == Tool.text || studio.part != null && (studio.tool == Tool.none || studio.tool == Tool.move));

  void _up(PointerEvent event) {
    if (_fingers.remove(event.pointer) == null) return;
    _hold?.cancel();
    if (_action == _Action.waiting && event is PointerUpEvent) {
      _tapped(event.localPosition);
      _action = _Action.done;
    }
    if (event is PointerCancelEvent) studio.handles.cancel();
    if (_fingers.isEmpty) {
      _finish();
      _action = _Action.done;
    }
  }

  void _finish() {
    if (_action == _Action.drag && _dragBy != (0.0, 0.0)) {
      final (dx, dy) = _dragBy;
      unawaited(_assembled ? studio.assembly.move([dx, dy, 0]).then((_) => view.drag(0, 0)) : studio.moveSelection(dx, dy));
    } else if (_action == _Action.handle) {
      unawaited(studio.handles.drop());
    } else if (_action == _Action.slide) {
      unawaited(studio.emboss.drop());
    } else if (_action == _Action.paint) {
      view.paint(2, _last.dx * _scale, _last.dy * _scale);
      unawaited(studio.strokeDone());
    }
    _dragBy = (0, 0);
  }

  void _tapped(Offset at) {
    if (studio.handles.held.value != null) {
      studio.handles.cancel();
      if (_hit == null || _inHand(_hit!)) return; // only touched
    }
    final now = DateTime.now();
    final twice = now.difference(_lastTap) < const Duration(milliseconds: 300) && (at - _lastTapAt).distance < 30;
    _lastTap = twice ? DateTime(0) : now;
    _lastTapAt = at;
    final hit = _hit, typing = FocusManager.instance.primaryFocus;
    if (typing?.context?.widget is EditableText) {
      typing!.unfocus(); // the plate needs the room of the keyboard
      if (hit == null) return;
    }
    if (studio.painting != null) {
      if (hit == null || !view.paint(0, at.dx * _scale, at.dy * _scale)) return;
      view.paint(2, at.dx * _scale, at.dy * _scale);
      unawaited(studio.strokeDone());
    } else if (twice) {
      unawaited(studio.engine.call('view.frame', {'selection': (_editable || _assembled && studio.assembly.chosen != null) && hit != null}));
    } else if (_assembled) {
      unawaited(_piece(at, hit?.instance));
    } else if (!_editable) {
      return;
    } else if (studio.tool == Tool.flat && hit != null) {
      unawaited(studio.edit('layflat', {'instance': hit.instance, 'normal': hit.normal}));
    } else if (studio.tool == Tool.text && hit != null) {
      unawaited(studio.emboss.touch(hit));
    } else if (studio.tool == Tool.ears) {
      unawaited(_ear(at));
    } else if (studio.tool == Tool.measure) {
      unawaited(_measured(at)); // also a little beside: an edge is thin for a finger
    } else if ((studio.tool == Tool.cut || studio.tool == Tool.heights) && hit == null) {
      return; // a finger beside the object does not lose the cut
    } else if (studio.tool == Tool.cut && studio.cut.joint.pins) {
      unawaited(_pin(at));
    } else if (studio.part != null && (hit == null || studio.selection.contains(hit.instance))) {
      // From part to part, and beside them back to the whole object.
      unawaited(hit == null ? studio.select(studio.selection) : studio.selectPart(hit.volume));
    } else if (hit == null) {
      unawaited(studio.select({}));
    } else if (!studio.selection.contains(hit.instance)) {
      unawaited(studio.select({hit.instance}));
    } else if (studio.scene.volume(hit.volume)?.stamp != null) {
      unawaited(studio.emboss.edit(hit.volume, instance: hit.instance));
    }
  }

  Future<void> _pin(Offset at) async {
    if (await studio.cut.touch(at.dx * _scale, at.dy * _scale)) await HapticFeedback.selectionClick();
  }

  Future<void> _ear(Offset at) async {
    if (await studio.ears.touch(at.dx * _scale, at.dy * _scale)) await HapticFeedback.selectionClick();
  }

  Future<void> _piece(Offset at, int? instance) async {
    if (await studio.assembly.touch(at.dx * _scale, at.dy * _scale, instance)) await HapticFeedback.selectionClick();
  }

  Future<void> _measured(Offset at) async {
    if (await studio.measure.touch(at.dx * _scale, at.dy * _scale, _scale)) await HapticFeedback.selectionClick();
  }

  void _held() {
    final hit = _hit;
    if (_action != _Action.waiting || hit == null || _assembled || studio.painting != null || studio.tool.one || studio.part != null) return;
    if (studio.handles.held.value != null) {
      if (_inHand(hit)) return;
      studio.handles.cancel();
    }
    _action = _Action.done;
    unawaited(HapticFeedback.mediumImpact());
    final next = {...studio.selection};
    if (!next.remove(hit.instance)) next.add(hit.instance);
    unawaited(studio.select(next));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _resize(constraints.biggest, MediaQuery.devicePixelRatioOf(context));
      studio.handles.show(_scale);
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        onPointerSignal: (event) {
          if (event is! PointerScrollEvent) return;
          final at = event.localPosition * _scale;
          view.gesture(Gesture.zoom, math.exp(-event.scrollDelta.dy / 400), at.dx, at.dy);
        },
        child: SizedBox.fromSize(
          size: _size,
          child: _texture != null
              // The iPhone gives the rows of the picture from the bottom.
              ? Transform.scale(
                  scaleY: Platform.isIOS ? -1 : 1,
                  child: Texture(textureId: _texture!, filterQuality: FilterQuality.low),
                )
              : RawImage(image: _image, fit: BoxFit.fill, filterQuality: FilterQuality.low),
        ),
      );
    },
  );
}
