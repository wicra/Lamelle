import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/engine/engine.dart';
import 'package:slicer_mobile/engine/models.dart';
import 'package:slicer_mobile/state/advisor.dart';
import 'package:slicer_mobile/ui/advisor_sheet.dart';

/// Postures with the measures that matter to the test.
Posture posture({
  List<double> up = const [0, 0, 1],
  double height = 50,
  double support = 0,
  double hanging = 0,
  double bridged = 0,
  double cost = 20,
  bool fits = true,
  bool diagonal = false,
  bool spun = false,
}) => Posture({
  'up': up,
  'height': height,
  'support': support,
  'hanging': hanging,
  'bridged': bridged,
  'cost': cost,
  'fits': fits,
  'diagonal': diagonal,
  'spun': spun,
  'needed': hanging > 60,
});

const down = [0.0, 0.0, -1.0], side = [1.0, 0.0, 0.0], leaning = [0.6, 0.0, 0.8];

Trial trial(Plan plan, {double minutes = 60, double grams = 20, double supports = 0, bool? needed = false, bool bridges = false}) =>
    Trial(plan, {'bridges': bridges, 'time': minutes * 60, 'grams': grams, 'supports': supports, 'needed': needed});

Presets presets({String print = '0.20mm Standard', bool own = false}) => Presets({
  'printer': {
    'preset': 'P',
    'model': 'P',
    'nozzle': '0.4',
    'size': [256, 256, 256],
  },
  'print': {'preset': print, 'label': print},
  'plate': '',
  'plates': <Json>[],
  'filamentPresets': <Json>[],
  'filaments': <Json>[],
  'prints': [
    for (final (name, height) in [('0.12mm Fine', .12), ('0.16mm Optimal', .16), ('0.20mm Standard', .2), ('0.20mm Strength', .2), ('0.28mm Extra Draft', .28)])
      {'name': name, 'label': name, 'layerHeight': height},
    if (own) {'name': print, 'label': print, 'layerHeight': .2, 'user': true},
  ],
});

ConfigValues config({Json values = const {}, Json saved = const {}}) => ConfigValues({
  'values': {'layer_height': '0.2', 'wall_loops': '2', 'sparse_infill_density': '15%', ...values},
  'saved': saved,
  'overridden': <String>[],
  'disabled': <String>[],
  'hidden': <String>[],
  'preset': '',
});

void main() {
  test('the postures sliced are the most promising ones, once each', () {
    final plans = posturePlans({
      7: [
        posture(hanging: 500, support: 30, cost: 40),
        posture(up: down, cost: 10, support: 2, height: 50),
        posture(up: side, cost: 12, support: 0, height: 60),
        posture(up: leaning, cost: 15, support: 3, height: 20),
      ],
    });
    expect([for (final p in plans) p.words], ['', 'Retournée', 'Couchée', 'Basculée de 37°']);
    expect(plans.first.request, {'turns': <Json>[]});
    expect(plans[1].request['turns'], [
      {'object': 7, 'up': down},
    ]);
  });

  test('a hollow object is also tried without supports under what holds by itself', () {
    // Already standing well: that comes first.
    final well = posturePlans({
      7: [posture(hanging: 100, bridged: 900, cost: 10), posture(up: side, cost: 30)],
    });
    expect([for (final p in well) p.words], ['', 'Creux sans supports', 'Couchée']);
    expect([for (final p in well) p.request['bridges']], [null, true, true]);
    // Or else what turns it, as a large object only gets one more trial.
    final badly = posturePlans({
      7: [posture(hanging: 900, bridged: 900, cost: 50), posture(up: side, cost: 10), posture(up: down, cost: 11), posture(up: leaning, cost: 12)],
    });
    expect([for (final p in badly) p.words], ['', 'Couchée', 'Retournée', 'Basculée de 37°', 'Creux sans supports']);
    // Several objects that stand well.
    final many = posturePlans({
      1: [posture(bridged: 300)],
      2: [posture()],
    });
    expect([for (final p in many) p.words], ['', 'Creux sans supports']);
    // What was tried is what is asked for.
    expect(trial(well[1], needed: true, bridges: true).request, {
      'turns': <Json>[],
      'values': {'enable_support': true},
      'bridges': true,
    });
    expect(trial(well[2]).request['bridges'], false);
    // Supports inside of a hollow object leave their marks there.
    expect(trial(well[0], needed: true).score, greaterThan(trial(well[1], needed: true, bridges: true).score));
  });

  test('with several objects, only those that gain something turn', () {
    final plans = posturePlans({
      1: [posture(cost: 40), posture(up: side, cost: 10)],
      2: [posture(cost: 11), posture(up: side, cost: 10.5)],
      3: [posture(fits: false, cost: 5), posture(up: side, cost: 9)],
    });
    expect(plans, hasLength(2));
    expect([for (final turn in plans.last.request['turns'] as List) (turn as Json)['object']], [1, 3]);
    expect(plans.last.words, '2 objets sur 3 posés autrement');
    expect(
      posturePlans({
        1: [posture()],
        2: [posture()],
      }),
      hasLength(1),
    );
  });

  test('supports cost more than the minutes they take', () {
    final now = trial(Plan(postures: {1: posture(hanging: 900)}), minutes: 60, supports: 12, needed: true);
    final lying = trial(Plan(postures: {1: posture(up: side)}), minutes: 65);
    expect(bestOf([now, lying], now), lying);
  });

  test('a small gain is not worth a change', () {
    final now = trial(Plan(postures: {1: posture()}), minutes: 60);
    final other = trial(Plan(postures: {1: posture(up: side)}), minutes: 58);
    expect(bestOf([now, other], now), now);
    expect(bestOf([other], null), other);
  });

  test('each goal has its profile', () {
    final now = config();
    expect(profileFor(Goal.fast, presets(), now)!.preset, '0.28mm Extra Draft');
    expect(profileFor(Goal.fine, presets(), now)!.preset, '0.12mm Fine');
    expect(profileFor(Goal.strong, presets(), now)!.preset, '0.20mm Strength');
    expect(profileFor(Goal.fast, presets(), config(values: {'layer_height': '0.28'})), null);
    expect(profileFor(Goal.fine, presets(), config(values: {'layer_height': '0.12'})), null);
    expect(profileFor(Goal.strong, presets(print: '0.20mm Strength'), now), null);
  });

  test('what the user changed is kept, but not what the goal is about', () {
    final now = config(
      values: {'wall_loops': '4', 'layer_height': '0.18', 'enable_support': '1'},
      saved: {'wall_loops': '2', 'layer_height': '0.2', 'enable_support': '0'},
    );
    expect(profileFor(Goal.fast, presets(), now)!.values, {'wall_loops': '4'});
    expect(profileFor(Goal.strong, presets(), now)!.values, {'layer_height': '0.18'});
  });

  test('a profile of the user stays, with only what the goal needs', () {
    final own = presets(print: 'Le mien', own: true);
    final fast = profileFor(Goal.fast, own, config())!;
    expect((fast.preset, fast.words), (null, 'Couches épaisses de 0,28\u00A0mm'));
    expect(fast.values, {'layer_height': .28});
    expect(profileFor(Goal.strong, own, config())!.values, {'wall_loops': 4, 'sparse_infill_density': '25%'});
    expect(profileFor(Goal.strong, own, config(values: {'wall_loops': '6', 'sparse_infill_density': '40%'})), null);
    // One object among others: the layers are those of the plate.
    expect(profileFor(Goal.fast, presets(), config(), wholePlate: false), null);
    expect(profileFor(Goal.strong, presets(), config(), wholePlate: false)!.preset, null);
  });

  test('supports go on or off as the slicing showed', () {
    expect(trial(const Plan(values: {'a': 1}), needed: true).request['values'], {'a': 1, 'enable_support': true});
    expect(trial(const Plan(), needed: null).request['values'], <String, dynamic>{});
  });

  test('tells the difference in words', () {
    final now = trial(const Plan(), minutes: 90, grams: 30, supports: 5);
    String words(Trial t) => changes(t, now).map((c) => '${c.better ? '+' : '-'}${c.text.replaceAll('\u00A0', ' ')}').join(', ');
    expect(words(trial(const Plan(), minutes: 65, grams: 25)), '+sans supports, +25 min de moins, +5 g de moins');
    expect(words(trial(const Plan(), minutes: 100, grams: 30, supports: 2)), '+3 g de supports en moins, -10 min de plus');
    expect(words(trial(const Plan(), minutes: 91, grams: 30.4, supports: 5.1)), '');
  });

  test('says at once what could be better', () {
    final hanging = posture(hanging: 400, support: 20, cost: 40);
    final free = posture(up: side, cost: 10);
    String look(List<List<Posture>> objects, {bool on = false}) => firstLook(objects, supportsOn: on).text;
    expect(
      look([
        [hanging, free],
      ]),
      'Posée autrement, cette pièce se passerait de supports.',
    );
    expect(
      look([
        [hanging, free],
        [hanging, free],
      ]),
      'Posés autrement, 2 objets se passeraient de supports.',
    );
    expect(
      look([
        [hanging],
      ]),
      contains('besoin de supports'),
    );
    expect(
      firstLook([
        [hanging],
      ], supportsOn: true).gain,
      false,
    );
    expect(
      firstLook([
        [free],
      ], supportsOn: false).gain,
      false,
    );
    expect(posture(up: side, diagonal: true).words, 'Couchée, en diagonale');
    expect(posture(diagonal: true, spun: true).words, 'En diagonale');
    expect(posture(spun: true).words, 'Tournée sur le plateau');
    final outside = posture(fits: false), diagonal = posture(diagonal: true, spun: true);
    expect(
      look([
        [outside, free],
      ]),
      'Posée autrement, cette pièce tient sur le plateau.',
    );
    expect(
      look([
        [outside, diagonal],
        [free],
      ]),
      'Posé autrement, 1 objet trop grand tiendrait sur le plateau en diagonale.',
    );
    expect(
      look([
        [outside],
      ]),
      startsWith('Trop grande'),
    );
  });
}
