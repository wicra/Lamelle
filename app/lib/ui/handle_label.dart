import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../state/studio.dart';
import 'widgets.dart';

/// What the finger does with a handle, where it does not hide it. Before the first time: what the handles are for.
class HandleLabel extends StatelessWidget {
  const HandleLabel({super.key});

  static const _colors = [Color(0xffd9363e), Color(0xff2f9e44), Color(0xff2b6fe0)];

  @override
  Widget build(BuildContext context) {
    final studio = context.studio, handles = studio.handles;
    return IgnorePointer(
      child: ValueListenableBuilder(
        valueListenable: handles.held,
        builder: (context, held, _) {
          if (held == null) {
            // One thing at a time: first that the piece slides.
            final later = studio.tool == Tool.none && studio.stage == Stage.prepare && !studio.discovery.knows('drag');
            final nothing = studio.scene.isEmpty && studio.stage != Stage.assembly;
            if (!handles.unknown || handles.grip == Grip.none || later || nothing) return const SizedBox.shrink();
            return Panel(
              radius: 14,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(switch (handles.grip) {
                Grip.move => 'Tirez une flèche pour déplacer la pièce.',
                Grip.size => 'Tirez le coin jaune pour changer la taille.',
                _ => 'Tirez une poignée pour tourner la pièce.',
              }, textAlign: TextAlign.center),
            );
          }
          final axis = held.axis.indexWhere((a) => a.abs() > .5);
          return Panel(
            radius: 14,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (held.grip != Grip.size) ...[
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(color: _colors[axis], shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    describeHeld(held),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// "+90° · à plat", "X +12,5 mm", "150 %".
String describeHeld(Held held) {
  String signed(double value) {
    final text = formatNumber(value.abs());
    return text == '0' ? text : '${value < 0 ? '−' : '+'}$text';
  }

  final axis = held.axis.indexWhere((a) => a.abs() > .5);
  switch (held.grip) {
    case Grip.turn:
      // Half a turn at most, on one side or the other.
      var angle = held.value.remainder(360);
      if (angle > 180) angle -= 360;
      if (angle <= -180) angle += 360;
      return '${signed(angle)}°${!held.flat || held.nothing
          ? ''
          : axis == 2
          ? ' · aligné'
          : ' · à plat'}';
    case Grip.move:
      return '${'XYZ'[axis]} ${signed(held.value * held.axis[axis].sign)} mm${held.flat ? ' · au centre' : ''}';
    case _:
      return '${formatNumber(held.value * 100, 0)} %';
  }
}
