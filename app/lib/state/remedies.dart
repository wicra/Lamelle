import 'dart:math' as math;

import '../engine/engine.dart';
import '../engine/models.dart';
import 'calibration.dart';

/// What can be wrong with a printed object, from the most common to the least.
enum Fault {
  loose('Elle s’est décollée, ou ses coins se lèvent'),
  strings('Des fils entre les parties'),
  gaps('Des trous, des lignes qui manquent'),
  shift('Des couches décalées d’un coup'),
  colours('Les couleurs se mélangent'),
  supports('Les supports ne se détachent pas'),
  overhang('Le dessous des surplombs est laid'),
  top('Le dessus a des trous ou des bosses'),
  foot('La base est plus large que le reste'),
  corners('Des bourrelets dans les angles'),
  ripples('Des ondulations près des arêtes'),
  weak('Elle casse entre les couches'),
  tight('Les pièces ne s’emboîtent pas'),
  stopped('L’impression s’est arrêtée seule');

  const Fault(this.title);

  final String title;
}

/// Where a remedy takes the user.
enum Place { purge, compare, control, printer }

/// One thing to do about a fault. The first ones are the most likely to work, or the easiest.
class Remedy {
  /// Something only hands can do.
  const Remedy.hand(this.title, this.why) : type = null, _change = null, test = null, place = null;

  const Remedy._set(this.type, this.title, this.why, this._change) : test = null, place = null;
  const Remedy.test(Test this.test, this.title, this.why) : type = null, _change = null, place = null;
  const Remedy.go(Place this.place, this.title, this.why) : type = null, _change = null, test = null;

  final String title, why;

  /// Of the profile that changes: "print" or "filament".
  final String? type;
  final Map<String, Turn> Function(ConfigValues now)? _change;
  final Test? test;
  final Place? place;

  /// What it would change now. Empty when that is already done, or as far as it is wise to go.
  Map<String, Turn> change(ConfigValues now) => {
    for (final MapEntry(:key, :value) in (_change?.call(now) ?? const <String, Turn>{}).entries)
      if (value.from != value.to && now.values.containsKey(key)) key: value,
  };
}

/// A setting, before and after.
typedef Turn = ({Object from, Object to, String unit});

double _number(ConfigValues now, String key) => double.tryParse(now.text(key).replaceFirst('%', '')) ?? 0;

/// Moves a number towards what helps, without going past [limit].
Turn _by(ConfigValues now, String key, double by, double limit, String unit, {int decimals = 0}) {
  final from = _number(now, key);
  final to = by > 0 ? math.max(from, math.min(from + by, limit)) : math.min(from, math.max(from + by, limit));
  return (from: from, to: double.parse(to.toStringAsFixed(decimals)), unit: unit);
}

Remedy _hotter(int by, String title, String why) => Remedy._set('filament', title, why, (now) {
  final low = _number(now, 'nozzle_temperature_range_low'), high = _number(now, 'nozzle_temperature_range_high');
  if (high <= low) return const {};
  return {
    for (final key in ['nozzle_temperature', 'nozzle_temperature_initial_layer'])
      if (by > 0 || key == 'nozzle_temperature') key: _by(now, key, by.toDouble(), by > 0 ? high : low, '°C'),
  };
});

const _plates = ['textured_plate_temp', 'hot_plate_temp'];

Remedy _plate(int by, String title, String why) => Remedy._set('filament', title, why, (now) {
  // Above, the plastic gets soft instead of holding better.
  final material = now.text('filament_type').toUpperCase();
  final most = material.startsWith('PLA')
      ? 65.0
      : material.startsWith('TPU')
      ? 60.0
      : material.startsWith('PETG')
      ? 85.0
      : 110.0;
  return {
    for (final key in _plates)
      for (final whole in [key, '${key}_initial_layer'])
        if (_number(now, whole) > 0) whole: _by(now, whole, by.toDouble(), by > 0 ? most : 35, '°C'),
  };
});

const _tapeMeasure = Remedy.hand(
  'Regarder la buse et la bobine',
  'Une buse à moitié bouchée ou une bobine emmêlée donnent exactement cela. Faites sortir du filament depuis la page « Contrôle » : il doit couler droit.',
);

List<Remedy> remediesFor(Fault fault) => switch (fault) {
  Fault.loose => [
    const Remedy.hand('Laver le plateau', 'De l’eau chaude et du liquide vaisselle, puis plus de doigts dessus. C’est la cause la plus fréquente.'),
    Remedy._set(
      'print',
      'Ajouter une bordure',
      'Quelques tours de filament autour de la pièce la retiennent. Ils s’enlèvent à la main.',
      (now) => {
        'brim_type': (from: now.text('brim_type'), to: 'outer_only', unit: ''),
        'brim_width': _by(now, 'brim_width', now.text('brim_type') == 'outer_only' ? 3 : math.max(0, 5 - _number(now, 'brim_width')), 10, 'mm'),
      },
    ),
    _plate(5, 'Chauffer un peu plus le plateau', 'Le plastique reste souple plus longtemps et tire moins sur les coins.'),
    Remedy._set(
      'print',
      'Ralentir la première couche',
      'Le filament a le temps de s’accrocher.',
      (now) => {
        'initial_layer_speed': _by(now, 'initial_layer_speed', -20, 20, 'mm/s'),
        'initial_layer_infill_speed': _by(now, 'initial_layer_infill_speed', -45, 30, 'mm/s'),
      },
    ),
    const Remedy.hand('Le caisson', 'Fermé pour l’ABS et l’ASA, qui craignent les courants d’air. Ouvert pour le PLA, qui ramollit au chaud.'),
  ],
  Fault.strings => [
    const Remedy.hand('Sécher le filament', 'Un filament humide fait des fils même bien réglé. S’il grésille en sortant de la buse, c’est lui.'),
    _hotter(-5, 'Imprimer un peu moins chaud', 'Plus fluide, le filament coule pendant les déplacements.'),
    const Remedy.test(Test.retraction, 'Régler la rétraction', 'Une petite tour montre de combien la buse doit retenir le filament.'),
    const Remedy.test(Test.temperature, 'Trouver la bonne température', 'Une tour imprimée de plus en plus froide : on garde l’étage le plus propre.'),
  ],
  Fault.gaps => [
    _tapeMeasure,
    Remedy._set(
      'filament',
      'Pousser le filament moins vite',
      'Trop vite, il n’a pas le temps de fondre. L’impression sera un peu plus longue.',
      (now) => {
        'filament_max_volumetric_speed': _by(
          now,
          'filament_max_volumetric_speed',
          -.2 * _number(now, 'filament_max_volumetric_speed'),
          4,
          'mm³/s',
          decimals: 1,
        ),
      },
    ),
    _hotter(5, 'Imprimer un peu plus chaud', 'Le filament fond mieux et sort plus facilement.'),
    const Remedy.test(Test.flow, 'Régler le débit', 'De petits carrés à comparer du doigt : le plus lisse donne le bon débit.'),
  ],
  Fault.shift => [
    const Remedy.hand('Regarder la mécanique', 'Rien ne doit gêner la tête ni le plateau, et les courroies doivent être tendues.'),
    Remedy._set(
      'print',
      'Contourner la pièce',
      'La buse n’accroche plus un bord qui se relève : elle évite de passer au-dessus.',
      (now) => {'reduce_crossing_wall': (from: now.text('reduce_crossing_wall'), to: '1', unit: '')},
    ),
    Remedy._set(
      'print',
      'Accélérer moins fort',
      'Les départs brusques font sauter les courroies.',
      (now) => {
        for (final key in ['default_acceleration', 'travel_acceleration', 'inner_wall_acceleration'])
          key: _by(now, key, -.4 * _number(now, key), 2000, 'mm/s²', decimals: 0),
      },
    ),
    const Remedy.go(Place.compare, 'Moins de surplombs', 'Une autre posture évite les bords qui se relèvent et cognent la buse.'),
  ],
  Fault.colours => [
    const Remedy.go(
      Place.purge,
      'Purger davantage',
      'Il reste de l’ancienne couleur dans la buse. Augmentez la quantité, ou seulement pour les deux couleurs concernées.',
    ),
    Remedy._set(
      'print',
      'Ne plus purger dans le remplissage',
      'À travers un filament clair ou des parois fines, le mélange se voit.',
      (now) => {'flush_into_infill': (from: now.text('flush_into_infill'), to: '0', unit: '')},
    ),
    Remedy._set(
      'print',
      'Des parois plus épaisses',
      'Elles cachent la couleur de l’intérieur.',
      (now) => {'wall_loops': _by(now, 'wall_loops', 1, 5, 'parois')},
    ),
  ],
  Fault.supports => [
    Remedy._set(
      'print',
      'Laisser plus d’espace au-dessus',
      'Les supports se détachent mieux. Le dessous de la pièce sera un peu moins lisse.',
      (now) => {'support_top_z_distance': _by(now, 'support_top_z_distance', .05, .35, 'mm', decimals: 2)},
    ),
    Remedy._set(
      'print',
      'Des supports en arbre',
      'Ils touchent moins la pièce et cassent d’un geste.',
      (now) => {if (!now.text('support_type').startsWith('tree')) 'support_type': (from: now.text('support_type'), to: 'tree(auto)', unit: '')},
    ),
    const Remedy.go(Place.compare, 'Moins de supports', 'Souvent, une autre posture les évite presque tous.'),
  ],
  Fault.overhang => [
    const Remedy.go(Place.compare, 'Poser la pièce autrement', 'C’est ce qui change le plus : l’app essaie plusieurs postures pour vous.'),
    Remedy._set(
      'print',
      'Ralentir au-dessus du vide',
      'Chaque ligne refroidit avant de tomber.',
      (now) => {
        for (final (key, least) in [('overhang_2_4_speed', 20.0), ('overhang_3_4_speed', 10.0), ('overhang_4_4_speed', 5.0)])
          if (!now.text(key).endsWith('%') && _number(now, key) > 0) key: _by(now, key, -.4 * _number(now, key), least, 'mm/s'),
      },
    ),
    _hotter(-5, 'Imprimer un peu moins chaud', 'Le filament se fige plus vite.'),
  ],
  Fault.top => [
    Remedy._set(
      'print',
      'Fermer le dessus avec plus de couches',
      'Trop fines, elles s’affaissent entre les lignes du remplissage.',
      (now) => {'top_shell_layers': _by(now, 'top_shell_layers', 2, 9, 'couches')},
    ),
    Remedy._set(
      'print',
      'Remplir un peu plus',
      'Les couches du dessus ont plus d’appuis.',
      (now) => {'sparse_infill_density': _by(now, 'sparse_infill_density', 10, 40, '%')},
    ),
    const Remedy.test(Test.flow, 'Régler le débit', 'Des bosses veulent dire trop de filament, des creux pas assez.'),
  ],
  Fault.foot => [
    Remedy._set(
      'print',
      'Rentrer la première couche',
      'Écrasée sur le plateau, elle déborde. On la dessine un peu plus petite.',
      (now) => {'elefant_foot_compensation': _by(now, 'elefant_foot_compensation', .1, .4, 'mm', decimals: 2)},
    ),
    _plate(-5, 'Chauffer un peu moins le plateau', 'Le bas de la pièce se fige plus vite. À éviter si elle tient déjà mal.'),
  ],
  Fault.corners => [
    const Remedy.test(
      Test.pressure,
      'Régler l’avance de pression',
      'C’est exactement ce qu’elle corrige : trop de filament à l’arrivée d’un angle, pas assez à la sortie.',
    ),
    const Remedy.test(Test.flow, 'Régler le débit', 'S’il y a trop de matière partout, et pas seulement dans les angles.'),
  ],
  Fault.ripples => [
    const Remedy.go(
      Place.control,
      'Refaire mesurer les vibrations',
      'Certaines imprimantes le font seules, depuis la page « Contrôle ». Posez-la d’abord sur un meuble qui ne bouge pas.',
    ),
    Remedy._set(
      'print',
      'Accélérer moins fort sur les parois',
      'La tête tremble moins après chaque angle.',
      (now) => {'outer_wall_acceleration': _by(now, 'outer_wall_acceleration', -.4 * _number(now, 'outer_wall_acceleration'), 1000, 'mm/s²')},
    ),
  ],
  Fault.weak => [
    _hotter(10, 'Imprimer plus chaud', 'Les couches se soudent mieux entre elles.'),
    Remedy._set(
      'filament',
      'Moins ventiler',
      'Refroidie trop vite, une couche ne colle pas à la suivante.',
      (now) => {'fan_max_speed': _by(now, 'fan_max_speed', -30, 20, '%'), 'fan_min_speed': _by(now, 'fan_min_speed', -30, 10, '%')},
    ),
    Remedy._set(
      'print',
      'Des parois plus épaisses',
      'Ce sont elles qui tiennent la pièce, bien plus que le remplissage.',
      (now) => {'wall_loops': _by(now, 'wall_loops', 2, 6, 'parois')},
    ),
    const Remedy.go(Place.compare, 'Coucher la pièce', 'Elle résiste mieux quand l’effort ne tire pas sur les couches.'),
  ],
  Fault.tight => [
    Remedy._set(
      'print',
      'Agrandir un peu les trous',
      'Le plastique se resserre en refroidissant : les trous sortent toujours plus petits.',
      (now) => {'xy_hole_compensation': _by(now, 'xy_hole_compensation', .05, .3, 'mm', decimals: 2)},
    ),
    Remedy._set(
      'print',
      'Rentrer la première couche',
      'Écrasée, elle bouche l’entrée des trous.',
      (now) => {'elefant_foot_compensation': _by(now, 'elefant_foot_compensation', .1, .4, 'mm', decimals: 2)},
    ),
    const Remedy.hand(
      'Mesurer le jeu de votre imprimante',
      '« Ajouter » › « Test de tolérance » : la plus petite cale qui tourne donne le jeu à laisser dans vos dessins.',
    ),
  ],
  Fault.stopped => [
    const Remedy.go(Place.printer, 'Voir ce que dit l’imprimante', 'Sa page explique une pause ou une erreur, et ce qu’il reste à imprimer.'),
    const Remedy.hand(
      'Regarder la bobine',
      'Finie, cassée ou emmêlée : c’est la cause la plus fréquente. Notez son poids dans l’app, elle vous préviendra avant de lancer.',
    ),
    const Remedy.hand('Coupure de courant', 'L’imprimante propose en général de reprendre quand on la rallume. Ne décollez pas la pièce avant.'),
  ],
};

/// What to send to the engine for these changes.
Json valuesOf(Map<String, Turn> change) => {
  for (final MapEntry(:key, :value) in change.entries) key: key == 'sparse_infill_density' ? '${(value.to as double).round()}%' : value.to,
};
