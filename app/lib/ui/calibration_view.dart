import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../state/calibration.dart';
import '../state/studio.dart';
import 'profiles_view.dart';
import 'widgets.dart';

const _icons = {
  Test.temperature: Icons.thermostat,
  Test.flow: Icons.grid_view,
  Test.pressure: Icons.crop_square,
  Test.retraction: Icons.swap_vert,
  Test.volumetric: Icons.speed,
  Test.frequency: Icons.graphic_eq,
  Test.damping: Icons.waves,
  Test.cornering: Icons.turn_right,
  Test.vfa: Icons.texture,
};

const _purpose = {
  Test.temperature: 'Une tour imprimée de plus en plus froid. La température est inscrite sur chaque étage.',
  Test.flow: 'Des carreaux imprimés avec un peu plus ou un peu moins de matière, indiqué sur chacun.',
  Test.pressure: 'Une tour carrée dont l’avance de pression augmente à chaque millimètre. Elle règle la netteté des coins.',
  Test.retraction: 'Deux colonnes entre lesquelles la buse passe sans arrêt. La rétraction augmente à chaque millimètre.',
  Test.volumetric: 'Une paroi imprimée de plus en plus vite, jusqu’à ce que la buse ne fonde plus assez de matière.',
  Test.frequency: 'Une tour imprimée vite. L’écho laissé après chaque angle s’efface à la bonne fréquence.',
  Test.damping: 'La même tour, aux fréquences trouvées avant, pour effacer ce qui reste de l’écho.',
  Test.cornering: 'Une tour dont les angles sont pris de plus en plus vite, jusqu’à ce qu’ils se déforment.',
  Test.vfa: 'Une étoile imprimée plus vite tous les 5 mm. Elle montre les vitesses auxquelles les moteurs laissent des rides.',
};

const _ways = {
  Way.tower: 'La plus précise : une tour carrée, à mesurer.',
  Way.line: 'La plus rapide : une seule couche de lignes, chacune avec sa valeur.',
  Way.pattern: 'Quelques couches de chevrons, avec leurs valeurs écrites au-dessus.',
};

const _reading = {
  Test.temperature: 'Choisissez l’étage le plus réussi : surface régulière, ponts droits, pas de fils.',
  Test.flow: 'Passez le doigt sur les carreaux et gardez le plus lisse, sans creux ni bourrelets.',
  Test.pressure: 'Mesurez la hauteur où les coins sont les plus nets, ni creusés ni gonflés.',
  Test.retraction: 'Mesurez la hauteur à partir de laquelle il n’y a plus de fils entre les colonnes.',
  Test.volumetric: 'Mesurez la hauteur où la paroi commence à avoir des trous ou à devenir mate.',
  Test.frequency: _faces,
  Test.damping: _faces,
  Test.cornering: 'Mesurez la plus grande hauteur où les angles sont encore nets, sans bosse ni écho.',
  Test.vfa: 'Mesurez où commencent et où finissent les rides verticales. Les parois extérieures éviteront ces vitesses.',
};
const _faces =
    'Sur chaque face, mesurez la hauteur où l’écho est le plus faible. La face avant donne Y, celle du côté donne X : les deux lettres sont gravées sur la tour rapide.';

String _howToRead(Calibration made) => switch (made.way) {
  Way.line => 'Gardez la ligne la plus régulière, sans creux ni bourrelet là où la vitesse change, et donnez sa valeur.',
  Way.pattern => 'Gardez le chevron à la pointe la plus nette, ni creusée ni gonflée, et donnez sa valeur.',
  Way.tower => _reading[made.test]!,
};

String _signed(double v) => v > 0 ? '+${formatNumber(v, 3)}' : formatNumber(v, 3).replaceFirst('-', '−');

/// The test prints that tune a filament or the printer.
class CalibrationPage extends StatelessWidget {
  const CalibrationPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const FitText('Calibrer', alignment: Alignment.centerLeft)),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 20),
        children: [
          const SectionTitle('Un filament'),
          _note(context, 'Les profils sont déjà bons. Ces tests vont plus loin, pour un filament précis. À faire dans cet ordre.'),
          for (final test in Test.values)
            if (!test.ofPrinter) _tile(context, test, '${test.index + 1}. ${test.title}'),
          const SectionTitle('L’imprimante'),
          _note(
            context,
            'Si votre imprimante mesure ses vibrations elle-même (page Contrôle), commencez par là. '
            'Une tour identique de bas en haut veut dire qu’elle ignore le réglage testé.',
          ),
          for (final test in Test.values)
            if (test.ofPrinter) _tile(context, test, test.title),
        ],
      ),
    ),
  );

  static Widget _note(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: Text(text, style: TextStyle(color: context.colors.onSurfaceVariant)),
  );

  static Widget _tile(BuildContext context, Test test, String title) => ListTile(
    leading: Icon(_icons[test]),
    title: Text(title),
    subtitle: Text(_purpose[test]!),
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    onTap: () => openPage<void>(context, CalibrationTestPage(test: test)),
  );
}

/// One test: the object to print, then what it shows.
class CalibrationTestPage extends StatefulWidget {
  const CalibrationTestPage({super.key, required this.test});

  final Test test;

  @override
  State<CalibrationTestPage> createState() => _CalibrationTestPageState();
}

class _CalibrationTestPageState extends State<CalibrationTestPage> {
  late final Studio _studio = context.readStudio;

  /// The object made last, which the result is read on.
  late final Calibration? _made = _studio.lastCalibration(widget.test);
  late var _slot = _made?.slot ?? 0;
  late var _next = _made ?? _usual();
  var _choices = const CalibrationChoices();
  double? _choice;
  late final List<double?> _measured = List.filled(_made?.measures.length ?? 0, null);

  Test get _test => widget.test;

  @override
  void initState() {
    super.initState();
    if (_test.ofPrinter) unawaited(_ask());
  }

  /// What depends on the printer: the filters it knows, how it takes corners, and the frequencies already found.
  Future<void> _ask() async {
    final [choices, printer] = await Future.wait([
      _studio.engine.call('calibration.choices'),
      _studio.engine.call('config', {'type': 'printer'}),
    ]);
    if (!mounted) return;
    setState(() {
      _choices = CalibrationChoices.from(choices as Json);
      final made = _made;
      if (made == null || (made.shaper.isNotEmpty && !_choices.shapers.contains(made.shaper)) || made.deviation != _choices.deviation) _next = _usual();
      if (_test != Test.damping) return;
      final values = ConfigValues(printer as Json);
      double? found(String key) => switch (double.tryParse(values.text(key))) {
        final v? when v > 0 => v,
        _ => null,
      };
      final shaper = values.text('input_shaping_type');
      _next = _next.copyWith(
        x: found('input_shaping_freq_x'),
        y: found('input_shaping_freq_y'),
        shaper: found('input_shaping_freq_x') != null && _choices.shapers.contains(shaper) ? shaper : null,
      );
    });
  }

  Calibration _usual([Way? way]) {
    final slots = _studio.presets.filaments;
    final slot = _slot.clamp(0, slots.length - 1);
    return Calibration.usual(_test, slot: slot, material: slots[slot].type, way: way ?? _made?.way ?? Way.tower, choices: _choices);
  }

  Future<void> _create() async {
    if (await _studio.startCalibration(_next) && mounted) Navigator.popUntil(context, (route) => route.isFirst);
  }

  Future<void> _apply(Calibration made, List<double> values) async {
    // The engine keeps the changes of one filament at a time: those of another one are not lost without a word.
    if (!made.test.ofPrinter && !(_studio.presets.filaments.elementAtOrNull(made.slot)?.dirty ?? false)) {
      if (await leaveChanges(context, 'filament') == null) return;
    }
    if (await _studio.applyCalibration(made, values) && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final filaments = studio.presets.filaments;
    final problem = _next.problem;
    final made = _made;
    final quiet = TextStyle(color: context.colors.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(title: FitText(_test.title, alignment: Alignment.centerLeft)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text(_purpose[_test]!, style: quiet),
            ),
            const SectionTitle('Imprimer l’objet'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (filaments.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final (i, f) in filaments.indexed)
                            ChoiceChip(
                              avatar: FilamentDot(color: f.color, label: '${i + 1}', size: 24),
                              label: Text(f.label),
                              showCheckmark: false,
                              selected: i == _slot,
                              onSelected: (_) => setState(() {
                                _slot = i;
                                _next = _usual(_next.way);
                              }),
                            ),
                        ],
                      ),
                    ),
                  if (_test == Test.pressure) ...[
                    _chips(Way.values, _next.way, (way) => way.title, (way) => setState(() => _next = _usual(way))),
                    Padding(
                      padding: const EdgeInsets.only(top: 4, bottom: 12),
                      child: Text(_ways[_next.way]!, style: quiet),
                    ),
                  ],
                  if (_next.towers.isNotEmpty) ...[
                    _chips(_next.towers, _next.tower, (tower) => tower.title, (tower) => setState(() => _next = _next.copyWith(tower: tower))),
                    const SizedBox(height: 10),
                  ],
                  if (_test == Test.frequency || _test == Test.damping) ...[
                    Text('Filtre du micrologiciel', style: quiet),
                    _chips(
                      _choices.shapers,
                      _next.shaper,
                      (shaper) => shaper == 'Default' ? 'Celui de l’imprimante' : shaper.replaceAll('_', ' '),
                      (shaper) => setState(() => _next = _next.copyWith(shaper: shaper)),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (_test == Test.flow)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Réglage fin'),
                      subtitle: const Text('Des écarts deux fois plus petits, à faire en second.'),
                      value: _next.fine,
                      onChanged: (value) => setState(() => _next = _next.copyWith(fine: value)),
                    )
                  else
                    _numbers(),
                  if (_test == Test.frequency) _otherRange(),
                  const SizedBox(height: 12),
                  if (_test == Test.cornering && _next.end > _choices.cornerMost)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text('Au-dessus de ${formatNumber(_choices.cornerMost)} ${_next.unit}, les couches risquent de se décaler.', style: quiet),
                    ),
                  if (problem != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(problem, style: TextStyle(color: context.colors.error)),
                    ),
                  FilledButton(onPressed: problem != null || studio.busy ? null : _create, child: const Text('Créer l’objet')),
                ],
              ),
            ),
            const SectionTitle('Lire le résultat'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: made == null
                  ? Text('Revenez ici une fois l’objet imprimé.', style: quiet)
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _result(made)),
            ),
          ],
        ),
      ),
    );
  }

  static String _describe(Calibration made) => [
    if (made.test == Test.pressure) made.way.title.toLowerCase(),
    if (made.towers.isNotEmpty) made.tower.title.toLowerCase(),
    'de ${formatNumber(made.start, 3)} à ${formatNumber(made.end, 3)} ${made.unit}'.trimRight(),
  ].join(', ');

  Widget _chips<T>(List<T> all, T chosen, String Function(T) name, ValueChanged<T> choose) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [for (final one in all) ChoiceChip(label: Text(name(one)), showCheckmark: false, selected: one == chosen, onSelected: (_) => choose(one))],
  );

  Widget _field(String label, String unit, double value, Calibration Function(double) change, {int digits = 2}) => Expanded(
    child: NumberField(label: label, unit: unit, value: fieldNumber(value, digits), onChanged: (text) => setState(() => _next = change(double.parse(text)))),
  );

  Widget _numbers() {
    final digits = _test == Test.pressure || _test == Test.damping || _next.deviation ? 4 : 2;
    const gap = SizedBox(width: 10);
    // Three fields side by side leave no room for the unit on a small screen.
    final wide = MediaQuery.sizeOf(context).width >= MediaQuery.textScalerOf(context).scale(360);
    final unit = _next.step > 0 && !wide ? '' : _next.unit;
    return Column(
      children: [
        const SizedBox(height: 6), // for the labels
        if (_test == Test.damping)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                _field('X trouvé', 'Hz', _next.x, (v) => _next.copyWith(x: v)),
                gap,
                _field('Y trouvé', 'Hz', _next.y, (v) => _next.copyWith(y: v)),
              ],
            ),
          ),
        Row(
          children: [
            _field('De', unit, _next.start, (v) => _next.copyWith(start: v), digits: digits),
            gap,
            _field('À', unit, _next.end, (v) => _next.copyWith(end: v), digits: digits),
            if (_test != Test.temperature && _next.step > 0) ...[
              gap,
              _field(
                switch (_test) {
                  Test.vfa => 'Par étage',
                  _ => _next.drawn ? 'Par ligne' : 'Par mm',
                },
                unit,
                _next.step,
                (v) => _next.copyWith(step: v),
                digits: digits,
              ),
            ],
          ],
        ),
      ],
    );
  }

  /// Printers whose bed moves do not vibrate the same way in both directions.
  Widget _otherRange() => Column(
    children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Autres fréquences en Y'),
        value: _next.startY != null,
        onChanged: (on) => setState(() => _next = on ? _next.rangeY(_next.start, _next.end) : _next.rangeY(null, null)),
      ),
      if (_next.startY != null)
        Row(
          children: [
            _field('Y de', 'Hz', _next.startY!, (v) => _next.rangeY(v, _next.endY)),
            const SizedBox(width: 10),
            _field('Y à', 'Hz', _next.endY!, (v) => _next.rangeY(_next.startY, v)),
          ],
        ),
    ],
  );

  List<Widget> _result(Calibration made) {
    final filaments = _studio.presets.filaments;
    final filament = filaments[made.slot.clamp(0, filaments.length - 1)].label;
    final values = made.choices.isNotEmpty
        ? [?_choice]
        : _measured.contains(null)
        ? const <double>[]
        : made.read(_measured.nonNulls.toList());
    final what = switch (made.test) {
      Test.cornering => 'l’impression',
      Test(ofPrinter: true) => 'l’imprimante',
      _ => filament,
    };
    final (least, most) = made.limits;
    return [
      if (_test != Test.flow && '${made.request}' != '${_next.request}')
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('Pour l’objet déjà créé : ${_describe(made)}.', style: TextStyle(color: context.colors.onSurfaceVariant)),
        ),
      Text(_howToRead(made)),
      const SizedBox(height: 12),
      if (made.choices.isNotEmpty)
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final choice in made.choices)
              ChoiceChip(
                label: Text(_test == Test.temperature ? '${choice.round()} °C' : _signed(choice)),
                showCheckmark: false,
                selected: _choice == choice,
                onSelected: (_) => setState(() => _choice = choice),
              ),
          ],
        )
      else
        Row(
          children: [
            for (final (i, label) in made.measures.indexed) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(
                child: NumberField(
                  label: label,
                  unit: made.drawn ? made.unit : 'mm',
                  value: _measured[i] == null ? '' : fieldNumber(_measured[i]!, made.drawn ? 4 : 2),
                  onChanged: (text) => setState(() => _measured[i] = double.parse(text).clamp(least, most)),
                ),
              ),
            ],
            if (made.measures.length == 1) ...[
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  made.drawn ? 'de ${formatNumber(least, 3)} à ${formatNumber(most, 3)}' : 'sur ${formatNumber(most)} mm',
                  style: TextStyle(color: context.colors.onSurfaceVariant),
                ),
              ),
            ],
          ],
        ),
      const SizedBox(height: 14),
      FilledButton.tonal(
        onPressed: values.isEmpty || _studio.busy ? null : () => _apply(made, values),
        child: FitText(
          values.isEmpty
              ? 'Régler $what'
              : made.test == Test.vfa
              ? 'Éviter ${calibrationValue(made, values)}'
              : 'Régler $what sur ${calibrationValue(made, values)}',
        ),
      ),
    ];
  }
}

/// What the test gives, as shown.
String calibrationValue(Calibration made, List<double> values) {
  final value = values.first;
  return switch (made.test) {
    Test.temperature => '${value.round()} °C',
    Test.flow => formatNumber(made.flow + value, 3),
    Test.pressure => formatNumber(value, 3),
    Test.retraction => '${formatNumber(value, 2)} mm',
    Test.volumetric => '${formatNumber(value)} mm³/s',
    Test.frequency => 'X ${formatNumber(value)} Hz, Y ${formatNumber(values.last)} Hz',
    Test.damping => 'X ${formatNumber(value, 3)}, Y ${formatNumber(values.last, 3)}',
    Test.cornering => '${formatNumber(value, made.deviation ? 3 : 1)} ${made.unit}',
    Test.vfa => 'de ${formatNumber(value, 0)} à ${formatNumber(values.last, 0)} mm/s',
  };
}

/// Above the buttons while a test object is on the plate.
class CalibrationBanner extends StatelessWidget {
  const CalibrationBanner({super.key, required this.request});

  final Json request;

  @override
  Widget build(BuildContext context) {
    final made = Calibration.from(request);
    if (made == null) return const SizedBox.shrink();
    final range = made.test == Test.flow ? '' : ' · ${formatNumber(made.start, 3)} à ${formatNumber(made.end, 3)} ${made.unit}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 0, 6),
      child: Row(
        children: [
          Icon(_icons[made.test], size: 20, color: context.colors.primary),
          const SizedBox(width: 10),
          Expanded(child: FitText('Test : ${made.test.title.toLowerCase()}$range'.trimRight(), alignment: Alignment.centerLeft)),
          TextButton(
            onPressed: () => openPage<void>(context, CalibrationTestPage(test: made.test)),
            child: const Text('Résultat'),
          ),
        ],
      ),
    );
  }
}
