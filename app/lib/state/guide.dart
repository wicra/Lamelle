import 'dart:async';
import 'dart:ui';

import '../engine/models.dart';
import '../figures.dart';
import 'assembly.dart';
import 'picture.dart';
import 'studio.dart';
import 'waste.dart';

/// What a step shows on the screen: a piece on the plate, the dot of its filament, the button that slices.
enum Spot { piece, dot, slice }

class GuideStep {
  const GuideStep({required this.title, required this.words, required this.action, required this.act, this.done, this.begin, this.spot});

  final String title, words, action;

  /// Does it for the user, who may as well do it alone.
  final Future<void> Function() act;

  /// Null for the last one: the user has read it.
  final bool Function()? done;
  final void Function()? begin;
  final Spot? spot;
}

/// Shows something for real on the plate, one step after the other. Each is over once it is done, by the user or by its button, in whatever way.
/// Nothing is locked meanwhile: one may do something else, or close it. For another subject, make another class like the one below.
abstract class Guide {
  Guide(this.studio);

  final Studio studio;

  /// Built again each time: their words tell what is on the plate now.
  List<GuideStep> get steps;

  /// The one that [Spot.piece] is about.
  SceneInstance? get pointed => null;

  /// It speaks of things that are still there.
  bool get relevant;

  int _at = 0;
  int get at => _at;
  GuideStep get step => steps[_at];
  bool get finished => _at == steps.length - 1;

  bool acting = false;

  /// Something changed in the app. Called for each change: it must stay quick.
  void look() {
    if (!relevant) {
      studio.guide = null;
      return;
    }
    if (studio.busy || studio.slicing) return;
    while (step.done?.call() ?? false) {
      _at++;
      step.begin?.call();
    }
  }

  Future<void> act() async {
    if (acting) return;
    acting = true;
    studio.tell();
    try {
      await step.act();
    } finally {
      acting = false;
      studio.tell();
    }
  }

  void close() {
    studio.guide = null;
    studio.tell();
  }
}

/// One colour for each piece, and what it costs. The example: the logo of a team, in four pieces that slide on each other.
class ColorGuide extends Guide {
  ColorGuide._(super.studio) {
    _worn = _colors;
  }

  /// Those of the logo, in the order of its pieces: what is around the letters, the d, the middle, the r.
  static const _inks = [Color(0xFF1B1E25), Color(0xFF35D07A), Color(0xFFF5F5F2), Color(0xFFFF5A2B)];

  static Future<bool> start(Studio studio) async {
    await studio.show(Stage.prepare);
    // What the user was doing stays as it is, on its plate.
    final plate = studio.scene.shown;
    if (!studio.scene.isEmpty || plate?.file != null || (plate?.locked ?? false)) {
      if (!await studio.plates.add()) return false;
    }
    final spools = spoolsFor(studio.presets.filaments);
    if (spools.all.length != studio.presets.filaments.length) await studio.setFilaments(spools.all);
    await studio.addReady('decider', 'Décider');
    final pieces = studio.scene.objects;
    if (pieces.length != _inks.length || studio.presets.filaments.length != spools.all.length) return false;
    for (final (i, piece) in pieces.indexed) {
      if (piece.extruder == spools.chosen[i]) continue;
      await studio.edit('extruder', {
        'objects': [piece.id],
        'extruder': spools.chosen[i],
      });
    }
    await studio.select({});
    studio.guide = ColorGuide._(studio);
    studio.tell();
    return true;
  }

  /// All the filaments, and the number of the one for each piece. With four of the same kind, they are what the user prints with: they serve, whatever their
  /// colours, each where it looks the most like the logo. Otherwise the colours that miss come after them.
  static ({List<FilamentSlot> all, List<int> chosen}) spoolsFor(List<FilamentSlot> now) {
    final all = [...now], chosen = List.filled(_inks.length, 0);
    final pairs = [
      for (final (i, f) in now.indexed)
        // Another material would not hold with the others.
        if (f.type == now.first.type)
          for (final (piece, ink) in _inks.indexed) (slot: i + 1, piece: piece, gap: colorGap(ink, f.color)),
    ]..sort((a, b) => a.gap.compareTo(b.gap));
    final enough = pairs.length >= _inks.length * _inks.length;
    for (final pair in pairs) {
      if (!enough && pair.gap > 25) break;
      if (chosen[pair.piece] == 0 && !chosen.contains(pair.slot)) chosen[pair.piece] = pair.slot;
    }
    for (final (piece, ink) in _inks.indexed) {
      if (chosen[piece] != 0) continue;
      all.add(now.first.copyWith(color: ink));
      chosen[piece] = all.length;
    }
    return (all: all, chosen: chosen);
  }

  late final String _worn;
  String get _colors => [for (final o in studio.scene.objects) '${o.extruder}', for (final f in studio.presets.filaments) formatColor(f.color)].join(' ');

  /// The letter that is shown first.
  SceneObject? get piece => studio.scene.objects.elementAtOrNull(1);

  @override
  SceneInstance? get pointed => piece?.instances.firstOrNull;

  /// What the plate cost when it was printed all together.
  ({Duration time, double grams, double wasted, int changes})? _before;

  bool get _sliced => studio.stage == Stage.preview && studio.result != null && !studio.outdated;

  @override
  bool get relevant => studio.scene.objects.length == _inks.length && studio.scene.objects.first.name == 'Contour';

  void _slicedOnce() {
    final result = studio.result;
    if (result != null) _before = (time: result.time, grams: result.grams, wasted: result.wasted, changes: result.filamentChanges);
  }

  Future<void> _change() async {
    final own = studio.selectedInstances.isEmpty ? piece : studio.scene.objectOf(studio.selection.first);
    if (own == null) return;
    await studio.edit('extruder', {
      'objects': [own.id],
      'extruder': own.extruder % studio.presets.filaments.length + 1,
    });
  }

  /// Once the new colour was seen: the button that slices is under the tools of the piece.
  void _leave() => unawaited(
    Future<void>.delayed(const Duration(milliseconds: 900), () async {
      if (studio.guide == this && step.spot == Spot.slice && studio.selection.isNotEmpty) await studio.select({});
    }),
  );

  Future<void> _together() async {
    await studio.show(Stage.assembly);
    final assembly = studio.assembly;
    if (PlatformDispatcher.instance.accessibilityFeatures.disableAnimations) return;
    for (var i = 24; i >= 0 && studio.stage == Stage.assembly && assembly.chosen == null; i--) {
      final far = i / 24;
      await assembly.spread(1 + (AssemblyModel.farthest - 1) * far * far * (3 - 2 * far));
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }

  static String _grams(double g) => '${formatNumber(g, g < 10 ? 1 : 0)}\u00A0g';

  @override
  List<GuideStep> get steps {
    final now = studio.result, before = _before;
    final model = (before?.grams ?? 0) - (before?.wasted ?? 0), several = (before?.wasted ?? 0) >= 2;
    final gains = [
      if (before != null && now != null) ...[
        if (several && now.wasted < before.wasted)
          '${_grams(now.wasted)} jetés au lieu de ${_grams(before.wasted)}'
        else if (now.filamentChanges < before.changes)
          '${now.filamentChanges} changements au lieu de ${before.changes}',
        if (now.time < before.time) '${formatDuration(now.time)} au lieu de ${formatDuration(before.time)}',
      ],
    ];
    return [
      GuideStep(
        title: 'Une pièce, une couleur',
        words: 'Le logo Décider est en quatre pièces, chacune avec son filament. Touchez une lettre.',
        action: 'Montrer',
        act: () async => await studio.select({?piece?.instances.first.id}),
        done: () => studio.selection.isNotEmpty || _sliced,
        spot: Spot.piece,
      ),
      GuideStep(
        title: 'Changez sa couleur',
        words: 'Touchez le rond à côté de son nom, puis un autre filament.',
        action: 'Montrer',
        act: _change,
        done: () => _colors != _worn || _sliced,
        spot: Spot.dot,
      ),
      GuideStep(
        title: 'Découpez',
        words: 'L’app calcule chaque couche, et ce que coûtent les changements de couleur.',
        action: 'Découper',
        act: studio.slice,
        begin: _leave,
        done: () => _sliced,
        spot: Spot.slice,
      ),
      GuideStep(
        title: several ? '${_grams(before!.wasted)} jetés pour ${_grams(model)} de logo' : '${before?.changes ?? 0} changements de filament',
        words: 'La buse change de couleur à chaque couche. Une pièce après l’autre, elle n’en change presque plus.',
        action: several ? 'Jeter moins' : 'Une par une',
        act: () async {
          if (await studio.edit('advice.apply', {'oneByOne': true})) await studio.slice();
        },
        begin: _slicedOnce,
        // Of no use when everything has the same colour.
        done: () => _sliced && (studio.presets.oneByOne || (_before?.changes ?? 0) < _inks.length),
      ),
      GuideStep(
        title: 'Et une fois monté ?',
        words: gains.isEmpty ? 'Voyez les pièces assemblées, comme sur votre bureau.' : '${gains.join(', ')}. Voyez maintenant les pièces assemblées.',
        action: 'Assembler',
        act: _together,
        done: () => studio.stage == Stage.assembly,
      ),
      GuideStep(
        title: 'À vous',
        words: 'Vos modèles marchent pareil : un filament par pièce. Pour plusieurs couleurs sur une seule, prenez « Peindre ».',
        action: 'Terminer',
        act: () async => close(),
      ),
    ];
  }
}
