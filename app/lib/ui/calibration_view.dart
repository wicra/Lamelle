import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../state/calibration.dart';
import '../state/studio.dart';
import 'widgets.dart';

const _icons = {
  Test.temperature: Icons.thermostat,
  Test.flow: Icons.grid_view,
  Test.pressure: Icons.crop_square,
  Test.retraction: Icons.swap_vert,
  Test.volumetric: Icons.speed,
};

const _purpose = {
  Test.temperature: 'Une tour imprimée de plus en plus froid. La température est inscrite sur chaque étage.',
  Test.flow: 'Des carreaux imprimés avec un peu plus ou un peu moins de matière, indiqué sur chacun.',
  Test.pressure: 'Une tour carrée dont l’avance de pression augmente à chaque millimètre. Elle règle la netteté des coins.',
  Test.retraction: 'Deux colonnes entre lesquelles la buse passe sans arrêt. La rétraction augmente à chaque millimètre.',
  Test.volumetric: 'Une paroi imprimée de plus en plus vite, jusqu’à ce que la buse ne fonde plus assez de matière.',
};

const _reading = {
  Test.temperature: 'Choisissez l’étage le plus réussi : surface régulière, ponts droits, pas de fils.',
  Test.flow: 'Passez le doigt sur les carreaux et gardez le plus lisse, sans creux ni bourrelets.',
  Test.pressure: 'Mesurez la hauteur où les coins sont les plus nets, ni creusés ni gonflés.',
  Test.retraction: 'Mesurez la hauteur à partir de laquelle il n’y a plus de fils entre les colonnes.',
  Test.volumetric: 'Mesurez la hauteur où la paroi commence à avoir des trous ou à devenir mate.',
};

String _signed(double v) => v > 0 ? '+${formatNumber(v, 3)}' : formatNumber(v, 3).replaceFirst('-', '−');

/// The test prints that tune a filament.
class CalibrationPage extends StatelessWidget {
  const CalibrationPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Calibrer un filament')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 20),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              'Les profils sont déjà bons. Ces tests vont plus loin, pour un filament précis. À faire dans cet ordre.',
              style: TextStyle(color: context.colors.onSurfaceVariant),
            ),
          ),
          for (final test in Test.values)
            ListTile(
              leading: Icon(_icons[test]),
              title: Text('${test.index + 1}. ${test.title}'),
              subtitle: Text(_purpose[test]!),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              onTap: () => openPage<void>(context, CalibrationTestPage(test: test)),
            ),
        ],
      ),
    ),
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
  double? _choice, _height;

  Test get _test => widget.test;

  Calibration _usual() {
    final slots = _studio.presets.filaments;
    return Calibration.usual(_test, slot: _slot.clamp(0, slots.length - 1), material: slots[_slot.clamp(0, slots.length - 1)].type);
  }

  Future<void> _create() async {
    if (!_studio.scene.isEmpty && _studio.scene.calibration == null) {
      final sure = await confirm(context, 'Le plateau actuel sera remplacé par l’objet de test.', title: 'Créer l’objet ?', yes: 'Créer', no: 'Annuler');
      if (sure != true) return;
    }
    if (await _studio.startCalibration(_next) && mounted) Navigator.popUntil(context, (route) => route.isFirst);
  }

  Future<void> _apply(Calibration made, double value) async {
    if (await _studio.applyCalibration(made, value) && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final filaments = studio.presets.filaments;
    final problem = _next.problem;
    final made = _made;
    final quiet = TextStyle(color: context.colors.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(title: Text(_test.title)),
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
                        children: [
                          for (final (i, f) in filaments.indexed)
                            ChoiceChip(
                              avatar: FilamentDot(color: f.color, label: '${i + 1}', size: 24),
                              label: Text(f.label),
                              showCheckmark: false,
                              selected: i == _slot,
                              onSelected: (_) => setState(() {
                                _slot = i;
                                _next = _usual();
                              }),
                            ),
                        ],
                      ),
                    ),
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
                  const SizedBox(height: 12),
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

  Widget _numbers() {
    final digits = _test == Test.pressure ? 4 : 2;
    Widget field(String label, double value, Calibration Function(double) change) => Expanded(
      child: NumberField(
        label: label,
        unit: _test.unit,
        value: fieldNumber(value, digits),
        onChanged: (text) => setState(() => _next = change(double.parse(text))),
      ),
    );
    return Row(
      children: [
        field('De', _next.start, (v) => _next.copyWith(start: v)),
        const SizedBox(width: 10),
        field('À', _next.end, (v) => _next.copyWith(end: v)),
        if (_test != Test.temperature) ...[const SizedBox(width: 10), field('Par mm', _next.step, (v) => _next.copyWith(step: v))],
      ],
    );
  }

  List<Widget> _result(Calibration made) {
    final filaments = _studio.presets.filaments;
    final filament = filaments[made.slot.clamp(0, filaments.length - 1)].label;
    final value = made.choices.isNotEmpty ? _choice : (_height == null ? null : made.at(_height!));
    return [
      Text(_reading[_test]!),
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
            Expanded(
              child: NumberField(
                label: 'Hauteur mesurée',
                unit: 'mm',
                value: _height == null ? '' : fieldNumber(_height!),
                onChanged: (text) => setState(() => _height = double.parse(text).clamp(0, made.height)),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text('sur ${formatNumber(made.height)} mm', style: TextStyle(color: context.colors.onSurfaceVariant)),
            ),
          ],
        ),
      const SizedBox(height: 14),
      FilledButton.tonal(
        onPressed: value == null || _studio.busy ? null : () => _apply(made, value),
        child: FitText(value == null ? 'Régler $filament' : 'Régler $filament sur ${calibrationValue(made, value)}'),
      ),
    ];
  }
}

/// The value given to the filament, as shown.
String calibrationValue(Calibration made, double value) => switch (made.test) {
  Test.temperature => '${value.round()} °C',
  Test.flow => formatNumber(made.flow + value, 3),
  Test.pressure => formatNumber(value, 3),
  Test.retraction => '${formatNumber(value, 2)} mm',
  Test.volumetric => '${formatNumber(value)} mm³/s',
};

/// Above the buttons while a test object is on the plate.
class CalibrationBanner extends StatelessWidget {
  const CalibrationBanner({super.key, required this.request});

  final Json request;

  @override
  Widget build(BuildContext context) {
    final made = Calibration.from(request);
    if (made == null) return const SizedBox.shrink();
    final range = made.test == Test.flow ? '' : ' · ${formatNumber(made.start, 3)} à ${formatNumber(made.end, 3)} ${made.test.unit}';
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
