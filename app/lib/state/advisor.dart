import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import 'studio.dart';

double _number(dynamic json) => (json as num? ?? 0).toDouble();

/// An object resting on one of its sides, as the engine measured it.
class Posture {
  Posture(Json j)
    : up = [for (final v in j['up'] as List) (v as num).toDouble()],
      height = _number(j['height']),
      support = _number(j['support']),
      hanging = _number(j['hanging']),
      bridged = _number(j['bridged']),
      scars = _number(j['scars']),
      shallow = _number(j['shallow']),
      risk = _number(j['risk']),
      cost = _number(j['cost']),
      needed = j['needed'] == true,
      fits = j['fits'] != false,
      diagonal = j['diagonal'] == true,
      spun = j['spun'] == true;

  /// What will point up. [0, 0, 1] is how the object stands now.
  final List<double> up;

  /// In mm, cm³ of supports, then mm²: held by supports, printed in the air from one wall to the other, marked by
  /// supports standing on the object, gentle slopes.
  final double height, support, hanging, bridged, scars, shallow;

  /// Of a fall, then everything together. In minutes, more or less.
  final double risk, cost;
  final bool needed, fits;

  /// Only fits from one corner of the plate to the other.
  final bool diagonal;

  /// Rests on the same side, but turned to fit on the plate.
  final bool spun;

  /// In degrees.
  double get turn => math.acos(up[2].clamp(-1.0, 1.0)) * 180 / math.pi;
  bool get current => turn < .5 && !spun;

  /// The traces of the supports and of the layers. In minutes too: how long one would print to avoid them.
  double get marks => .02 * (hanging + scars) + .005 * shallow;

  String get words {
    final side = switch (turn) {
      < 1 => '',
      > 178 => 'Retournée',
      > 85 && < 95 => 'Couchée',
      final angle => 'Basculée de ${angle.round()}°',
    };
    if (diagonal) return side.isEmpty ? 'En diagonale' : '$side, en diagonale';
    return side.isEmpty && spun ? 'Tournée sur le plateau' : side;
  }
}

/// What would change: the side some objects rest on, the profile, a few settings.
class Plan {
  const Plan({this.objects, this.postures = const {}, this.preset, this.values = const {}, this.bridges = false});

  /// The only ones concerned, or null for the whole plate.
  final List<int>? objects;
  final Map<int, Posture> postures;
  final String? preset;
  final Json values;

  /// No supports under what holds from one wall to the other, unless the user painted them.
  final bool bridges;

  Json get request => {
    'objects': ?objects,
    'turns': [
      for (final MapEntry(key: object, value: posture) in postures.entries)
        if (!posture.current) {'object': object, 'up': posture.up},
    ],
    'preset': ?preset,
    if (values.isNotEmpty) 'values': values,
    if (bridges) 'bridges': true,
  };

  Plan withProfile(Profile profile) => Plan(objects: objects, postures: postures, preset: profile.preset, values: profile.values, bridges: true);

  double get height => postures.values.fold(0, (most, p) => math.max(most, p.height));

  /// "Couchée", when something turns.
  String get words {
    final turned = postures.values.where((p) => !p.current).toList();
    if (turned.isEmpty) return bridges && preset == null && values.isEmpty ? 'Creux sans supports' : '';
    return postures.length == 1
        ? turned.single.words
        : '${turned.length} objet${turned.length > 1 ? 's' : ''} sur ${postures.length} posé${turned.length > 1 ? 's' : ''} autrement';
  }
}

/// A plan that was really sliced.
class Trial {
  Trial(this.plan, Json j, {this.words = ''})
    : time = Duration(seconds: _number(j['time']).round()),
      grams = _number(j['grams']),
      supports = _number(j['supports']),
      layers = j['layers'] as int? ?? 0,
      needed = j['needed'] as bool?,
      bridges = j['bridges'] == true,
      picture = j['picture'] as String? ?? '';

  final Plan plan;

  /// What its profile changes.
  final String words;
  final Duration time;

  /// Everything, then the supports alone.
  final double grams, supports;
  final int layers;

  /// Whether supports must be on. Null when that is left as it is.
  final bool? needed;

  /// Some places are left without supports, because they hold by themselves.
  final bool bridges;
  final String picture;

  double get minutes => time.inSeconds / 60;

  /// The lower the better: minutes of printing, with what the supports to take off, the marks and the risks are worth.
  double get score =>
      minutes + 2 * supports + plan.postures.values.fold(0.0, (sum, p) => sum + p.risk + (needed ?? true ? p.marks + (bridges ? 0 : .02 * p.bridged) : 0));

  Json get request => {
    ...plan.request,
    'values': {...plan.values, 'enable_support': ?needed},
    if (plan.bridges) 'bridges': bridges,
  };
}

/// What a proposal is best at.
enum Goal {
  best('Recommandée'),
  fewerSupports('Moins de supports'),
  fast('Rapide'),
  strong('Solide'),
  fine('Soignée');

  const Goal(this.label);

  final String label;
}

/// The settings that serve a goal.
typedef Profile = ({String? preset, Json values, String words});

/// The present posture of every object, then others worth a real slicing, the most promising first.
List<Plan> posturePlans(Map<int, List<Posture>> postures, {List<int>? objects}) {
  Plan plan(Posture Function(List<Posture>) choose, {bool bridges = true}) =>
      Plan(objects: objects, postures: postures.map((id, list) => MapEntry(id, choose(list))), bridges: bridges);
  final now = plan((list) => list.first, bridges: false);
  // The same posture, when supports would fill what holds by itself.
  final free = postures.values.any((list) => list.first.fits && list.first.bridged > _worthFreeing);
  if (postures.length > 1) {
    // Too many combinations: the best one of each object, unless it hardly changes anything.
    final other = plan((list) => list.length > 1 && worthTurning(list.first, list[1]) ? list[1] : list.first);
    return [now, if (free || other.postures.values.any((p) => !p.current)) other];
  }
  final others = postures.values.first.skip(1).toList();
  final same = [if (free) plan((list) => list.first)];
  if (others.isEmpty) return [now, ...same];
  // The engine sorted them by what they cost altogether. The one with the least supports, then the flattest one, may
  // turn out better once sliced.
  final chosen = <Posture>{others.first};
  chosen.add(others.reduce((a, b) => b.support < a.support ? b : a));
  final near = others.where((p) => p.cost < others.first.cost * 2 + 10);
  chosen.add(near.reduce((a, b) => b.height < a.height ? b : a));
  chosen.addAll(near.take(4));
  final turned = [for (final posture in chosen.take(4)) plan((_) => posture)];
  // Last, unless the object already stands well.
  return [
    now,
    if (now.postures.values.single.cost <= others.first.cost) ...[...same, ...turned] else ...[...turned.take(4 - same.length), ...same],
  ];
}

/// In mm². Below, a few grams at most.
const _worthFreeing = 60.0;

bool worthTurning(Posture now, Posture other) => !now.fits && other.fits || now.cost - other.cost > math.max(1.5, now.cost * .1);

/// The best of all, or how things are now when nothing is clearly better.
Trial bestOf(Iterable<Trial> tried, Trial? now) {
  final best = tried.reduce((a, b) => b.score < a.score ? b : a);
  return now != null && now.score - best.score < math.max(1, now.score * .05) ? now : best;
}

/// Null when the plate already has what the goal needs.
Profile? profileFor(Goal goal, Presets presets, ConfigValues now, {bool wholePlate = true}) {
  final current = presets.prints.where((p) => p.name == presets.print).firstOrNull;
  final height = double.tryParse(now.text('layer_height')) ?? 0;
  final walls = int.tryParse(now.text('wall_loops')) ?? 2;
  final infill = double.tryParse(now.text('sparse_infill_density').replaceFirst('%', '')) ?? 15;
  final made = presets.prints.where((p) => !p.user).toList()..sort((a, b) => a.layerHeight.compareTo(b.layerHeight));
  // A profile of the user stays: only what the goal needs changes in it.
  final own = !wholePlate || current == null || current.user;
  const about = {
    Goal.fast: {'layer_height'},
    Goal.fine: {'layer_height'},
    Goal.strong: {'wall_loops', 'sparse_infill_density', 'top_shell_layers', 'bottom_shell_layers', 'sparse_infill_pattern'},
  };
  Profile with_(PresetItem preset, String words) => (
    preset: preset.name,
    // What the user changed since, except for what the profile is chosen for.
    values: {
      for (final key in now.saved.keys)
        if (key != 'enable_support' && !about[goal]!.contains(key)) key: now.values[key],
    },
    words: words,
  );
  String mm(double v) => '${v.toStringAsFixed(2).replaceFirst('.', ',')}\u00A0mm';

  switch (goal) {
    case Goal.strong:
      final strong = made.where((p) => p.label.endsWith('Strength')).firstOrNull;
      const words = 'Parois et remplissage renforcés';
      if (strong != null && !own) return strong.name == presets.print && now.saved.isEmpty ? null : with_(strong, words);
      if (walls >= 5 && infill >= 25) return null;
      return (
        preset: null,
        values: {'wall_loops': math.max(walls, math.min(walls + 2, 5)), 'sparse_infill_density': '${math.max(infill, 25).round()}%'},
        words: words,
      );
    case Goal.fast:
      final thick = made.lastOrNull;
      if (!wholePlate || thick == null || thick.layerHeight < height + .02) return null;
      final words = 'Couches épaisses de ${mm(thick.layerHeight)}';
      return own ? (preset: null, values: {'layer_height': thick.layerHeight}, words: words) : with_(thick, words);
    case Goal.fine:
      final thin = made.where((p) => p.label.endsWith('mm Fine')).firstOrNull ?? made.firstOrNull;
      if (!wholePlate || thin == null || thin.layerHeight == 0 || thin.layerHeight > height - .02) return null;
      final words = 'Couches fines de ${mm(thin.layerHeight)}';
      return own ? (preset: null, values: {'layer_height': thin.layerHeight}, words: words) : with_(thin, words);
    case Goal.best || Goal.fewerSupports:
      return null;
  }
}

/// Finds better ways to print what is on the plate, and slices them for real to compare them.
class Advisor extends ChangeNotifier {
  Advisor(this._studio);

  final Studio _studio;

  /// The plate as it is, or why it cannot be sliced.
  Trial? now;
  String? problem;

  /// What was found, in the order of the goals. Null: still being looked for.
  Map<Goal, Trial?> proposals = const {};

  /// The other postures that were sliced, the best first. The numbers do not know which face must be beautiful.
  List<Trial> others = const [];

  /// Nothing beats the present configuration.
  bool get alreadyBest => proposals[Goal.best] != null && identical(proposals[Goal.best], now);

  /// Supports are needed, but off.
  bool get supportsMissing => now?.needed == true && !_supportsOn;

  bool running = false, stopped = false;
  String step = '';

  /// How many were tried, out of how many, and how many could be sliced.
  int done = 0, total = 0, sliced = 0;
  double get progress => total == 0 ? 0 : ((done + _percent / 100) / total).clamp(0, 1);
  Duration took = Duration.zero;

  /// The objects it is about, when it is not the whole plate.
  List<int>? scope;

  double _percent = 0;
  bool _supportsOn = false, _disposed = false;
  Object? _key;
  Future<void>? _search;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// The selection when it is only a part of the plate.
  List<int>? get _selected {
    final chosen = [for (final o in _studio.selectedObjects) o.id];
    return chosen.isEmpty || chosen.length == _studio.scene.objects.length ? null : chosen;
  }

  /// Looks for the best configuration, unless nothing changed since the last time.
  Future<void> start() async {
    final selected = _selected;
    final key = (_studio.scene, _studio.presets, '$selected');
    if (key == _key && !stopped) return;
    await stop();
    _key = key;
    scope = selected;
    now = problem = null;
    proposals = const {};
    others = const [];
    stopped = false;
    running = true;
    done = sliced = 0;
    total = 5;
    step = '';
    _changed();
    await (_search = _run());
  }

  /// Leaves what was found so far.
  Future<void> stop() async {
    if (!running) return;
    stopped = true;
    // Asked until it is heard: between two slicings, there is nothing to cancel.
    while (running) {
      _studio.engine.cancel();
      await Future.any([_search ?? Future.value(), Future<void>.delayed(const Duration(milliseconds: 100))]);
    }
  }

  Future<void> _run() async {
    final since = Stopwatch()..start();
    final device = _studio.device;
    var told = -1;
    final timer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      final percent = _studio.engine.progress().percent;
      if (percent >= 0) _percent = percent.toDouble();
      final whole = (progress * 100).round();
      if (since.elapsedMilliseconds > 1500 && whole != told) unawaited(device.working('Comparaison en cours', told = whole));
      _changed();
    });
    try {
      await _studio.saveNow();
      await _compare(since);
    } on EngineException catch (e) {
      if (!e.canceled) problem = Studio.words(e.message);
    } finally {
      timer.cancel();
      took = since.elapsed;
      running = false;
      proposals = {for (final MapEntry(:key, :value) in proposals.entries) key: ?value};
      unawaited(device.working(stopped || told < 0 ? '' : 'Comparaison terminée', null));
      _changed();
    }
  }

  Future<void> _compare(Stopwatch since) async {
    final engine = _studio.engine, scene = _studio.scene, presets = _studio.presets;
    final config = ConfigValues(await engine.call('config', {'type': 'print'}) as Json);
    final objects = [
      for (final o in scene.objects)
        if (scope?.contains(o.id) ?? o.instances.any((i) => i.printable)) o,
    ];
    if (objects.isEmpty) {
      problem = 'Il n’y a rien à imprimer sur ce plateau.';
      return;
    }
    _supportsOn = objects.every((o) => (o.config['enable_support'] ?? config.text('enable_support')) == '1');

    // What was chosen for some heights only makes sense in this posture.
    final turnable = scene.layerCodes.isEmpty && scene.calibration == null;
    final postures = <int, List<Posture>>{};
    for (final object in objects) {
      final list = [
        for (final p in await engine.call('advice', {'object': object.id}) as List) Posture(p as Json),
      ];
      postures[object.id] = turnable && !object.variableLayers ? list : [list.first];
    }
    final plans = posturePlans(postures, objects: scope);
    final profiles = {
      for (final goal in [Goal.fast, Goal.strong, Goal.fine]) goal: ?profileFor(goal, presets, config, wholePlate: scope == null),
    };
    proposals = {Goal.best: null, for (final goal in profiles.keys) goal: null};
    total = plans.length + profiles.length;

    now = await _try(plans.first, 'Configuration actuelle', first: true);
    // A large plate takes long to slice: fewer trials.
    final slow = since.elapsed.inSeconds;
    final turned = plans
        .skip(1)
        .take(
          slow > 40
              ? 1
              : slow > 12
              ? 2
              : 4,
        )
        .toList();
    if (slow > 40) profiles.remove(Goal.fine);
    if (slow > 90) profiles.remove(Goal.strong);
    proposals = {Goal.best: null, for (final goal in profiles.keys) goal: null};
    total = 1 + turned.length + profiles.length;

    final tried = [?now];
    for (final (i, plan) in turned.indexed) {
      if (await _try(plan, turned.length == 1 ? 'Autre posture' : 'Autre posture ${i + 1} sur ${turned.length}') case final Trial trial) tried.add(trial);
    }
    if (tried.isEmpty) return;
    final best = bestOf(tried, now);
    final light = tried.reduce((a, b) => b.supports < a.supports ? b : a);
    proposals = {
      Goal.best: best,
      if (!identical(light, now) && best.supports > .5 && light.supports < best.supports * .6) Goal.fewerSupports: light,
      for (final goal in profiles.keys) goal: null,
    };
    others = [
      for (final trial in tried)
        if (!proposals.containsValue(trial) && !identical(trial, now)) trial,
    ]..sort((a, b) => a.score.compareTo(b.score));
    _changed();

    for (final MapEntry(key: goal, value: profile) in profiles.entries) {
      final base = switch (goal) {
        Goal.fast => tried.reduce((a, b) => b.minutes + 2 * b.supports < a.minutes + 2 * a.supports ? b : a),
        // Layers come apart more easily than they break: the lower, the better.
        Goal.strong => tried.where((t) => t.score <= best.score * 1.3).reduce((a, b) => b.plan.height < a.plan.height * .95 ? b : a),
        _ => best,
      };
      final trial = await _try(base.plan.withProfile(profile), goal.label, words: profile.words);
      if (trial != null) proposals = {...proposals, goal: trial};
      _changed();
    }
  }

  Future<Trial?> _try(Plan plan, String what, {String words = '', bool first = false}) async {
    if (stopped) return null;
    step = what;
    _percent = 0;
    _changed();
    try {
      final trial = Trial(plan, await _studio.engine.call('advice.try', plan.request) as Json, words: words);
      sliced++;
      return trial;
    } on EngineException catch (e) {
      if (!e.canceled) debugPrint('$what: $e');
      if (first && !e.canceled) problem = Studio.words(e.message);
      return null;
    } finally {
      done++;
      _percent = 0;
    }
  }

  /// Puts a proposal on the plate, exactly as it was sliced. One step to undo.
  Future<bool> apply(Trial trial) async {
    await stop();
    return _studio.edit('advice.apply', trial.request);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// What to say about objects that were just added.
({String text, bool gain}) firstLook(List<List<Posture>> objects, {required bool supportsOn}) {
  final many = objects.length > 1;
  final outside = objects.where((list) => !list.first.fits).toList();
  final inside = outside.where((list) => list.length > 1).toList();
  if (inside.isNotEmpty) {
    final diagonal = inside.every((list) => list[1].diagonal) ? ' en diagonale' : '';
    return (
      text: many
          ? 'Posé${inside.length > 1 ? 's' : ''} autrement, ${inside.length} objet${inside.length > 1 ? 's' : ''} trop grand${inside.length > 1 ? 's' : ''} tiendrai${inside.length > 1 ? 'en' : ''}t sur le plateau$diagonal.'
          : 'Posée autrement, cette pièce tient sur le plateau$diagonal.',
      gain: true,
    );
  }
  if (!many && outside.isNotEmpty) return (text: 'Trop grande pour ce plateau dans tous les sens : réduisez-la ou coupez-la.', gain: false);
  final turned = objects.where((list) => list.length > 1 && worthTurning(list.first, list[1])).toList();
  final freed = turned.where((list) => list.first.needed && !list[1].needed).length;
  if (freed > 0) {
    return (
      text: many
          ? 'Posés autrement, $freed objet${freed > 1 ? 's' : ''} se passerai${freed > 1 ? 'en' : ''}t de supports.'
          : 'Posée autrement, cette pièce se passerait de supports.',
      gain: true,
    );
  }
  if (turned.any((list) => list.first.needed && list[1].support < list.first.support * .6)) {
    return (
      text: many ? 'Posés autrement, ces objets demanderaient moins de supports.' : 'Posée autrement, cette pièce demanderait moins de supports.',
      gain: true,
    );
  }
  if (turned.any((list) => list[1].height < list.first.height * .7)) {
    return (text: many ? 'Posés autrement, ces objets s’imprimeraient plus vite.' : 'Posée autrement, cette pièce s’imprimerait plus vite.', gain: true);
  }
  if (!supportsOn && objects.any((list) => list.first.needed)) {
    return (
      text: many ? 'Des objets ont besoin de supports, désactivés pour l’instant.' : 'Cette pièce a besoin de supports, désactivés pour l’instant.',
      gain: true,
    );
  }
  return (text: 'Posture, vitesse, solidité : comparez les meilleures configurations.', gain: false);
}
