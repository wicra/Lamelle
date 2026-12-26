import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import 'logo.dart';
import 'waste_sheet.dart';
import 'widgets.dart';

/// How much filament the printer throws away at each change of colour, to clean its nozzle.
class PurgePage extends StatefulWidget {
  const PurgePage({super.key});

  @override
  State<PurgePage> createState() => _PurgePageState();
}

class _PurgePageState extends State<PurgePage> {
  late final _studio = context.readStudio;
  ({List<Purge> nozzles, List<double> densities})? _state;

  /// The infill takes a part of it.
  bool _inside = false;

  /// While the slider is held.
  double? _multiplier;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    await null; // called while the screen is being built
    final state = await _studio.run(_studio.purge);
    final print = await _studio.run(() async => ConfigValues(await _studio.engine.call('config', {'type': 'print'}) as Json));
    if (!mounted) return;
    setState(() {
      _state = state;
      _inside = print?.text('flush_into_infill') == '1';
    });
  }

  Future<void> _set(Json change) async {
    final state = await _studio.setPurge(change);
    if (!mounted) return;
    if (state == null) return _load();
    setState(() {
      _state = state;
      _multiplier = null;
    });
  }

  Future<void> _ask(int nozzle, int from, int to) async {
    final purge = _state!.nozzles[nozzle];
    final volume = await showDialog<double>(
      context: context,
      builder: (_) => _VolumeDialog(
        from: _studio.presets.filaments[from],
        to: _studio.presets.filaments[to],
        numbers: (from + 1, to + 1),
        value: purge.volumes[from][to],
        automatic: purge.automatic[from][to],
      ),
    );
    if (volume != null) await _set({'nozzle': nozzle, 'from': from, 'to': to, 'volume': volume});
  }

  @override
  Widget build(BuildContext context) {
    final filaments = context.studio.presets.filaments;
    final state = _state;
    final ready = state != null && state.densities.length == filaments.length && filaments.length > 1;
    return Scaffold(
      appBar: AppBar(
        title: const FitText('Purge entre couleurs', alignment: Alignment.centerLeft),
        actions: [
          if (ready && state.nozzles.any((n) => n.changed)) TextButton(onPressed: () => _set({'automatic': true}), child: const Text('Automatique')),
        ],
      ),
      body: SafeArea(
        child: !ready
            ? const Waiting()
            : ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  const PanelText(
                    'Avant chaque changement de filament, l’imprimante vide sa buse. Trop peu, et l’ancienne couleur se voit encore ; trop, et du filament part à la poubelle.',
                  ),
                  const WasteAdvice(always: true, margin: EdgeInsets.fromLTRB(16, 4, 16, 8)),
                  SwitchListTile(
                    title: const Text('Dans le remplissage'),
                    subtitle: const Text('Une partie se vide à l’intérieur des pièces, au lieu d’être jetée'),
                    value: _inside,
                    onChanged: (on) async {
                      setState(() => _inside = on);
                      await _studio.setPrint({'flush_into_infill': on});
                    },
                  ),
                  for (final (i, purge) in state.nozzles.indexed) ...[
                    SectionTitle(state.nozzles.length > 1 ? 'Buse ${i + 1}' : 'Quantité'),
                    _amount(i, purge, state.densities),
                    const SectionTitle('D’un filament à l’autre, en mm³'),
                    _table(i, purge, filaments),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _amount(int nozzle, Purge purge, List<double> densities) {
    final value = _multiplier ?? purge.multiplier;
    final density = densities.fold(0.0, (sum, d) => sum + d) / densities.length;
    final grams = purge.average / purge.multiplier * value * density / 1000;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 8, right: 16),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  label: 'Quantité purgée',
                  child: Slider(
                    value: value.clamp(.1, 3),
                    min: .1,
                    max: 3,
                    divisions: 58,
                    semanticFormatterCallback: (v) => '${(v * 100).round()} %',
                    onChanged: (v) => setState(() => _multiplier = v),
                    onChangeEnd: (v) => _set({'nozzle': nozzle, 'multiplier': (v * 20).round() / 20}),
                  ),
                ),
              ),
              SizedBox(
                width: 60,
                child: FitText('${(value * 100).round()} %', alignment: Alignment.centerRight, style: context.texts.titleMedium),
              ),
            ],
          ),
        ),
        PanelText('En moyenne, ${formatNumber(grams, 2)} g de filament par changement.'),
      ],
    );
  }

  Widget _table(int nozzle, Purge purge, List<FilamentSlot> filaments) {
    const line = 54.0; // what is left inside is enough for a finger
    Widget dot(int i) => FilamentDot(color: filaments[i].color, label: '${i + 1}');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // What was in the nozzle stays in sight.
          Column(
            children: [
              const SizedBox(
                height: line,
                width: 58,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FitText('De \\ vers', style: TextStyle(fontSize: 12.5)),
                ),
              ),
              for (var from = 0; from < filaments.length; from++)
                SizedBox(
                  height: line,
                  width: 58,
                  child: Align(alignment: Alignment.centerLeft, child: dot(from)),
                ),
            ],
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Column(
                children: [
                  Row(
                    children: [
                      for (var to = 0; to < filaments.length; to++)
                        SizedBox(
                          height: line,
                          width: 68,
                          child: Center(child: dot(to)),
                        ),
                    ],
                  ),
                  for (var from = 0; from < filaments.length; from++)
                    Row(
                      children: [
                        for (var to = 0; to < filaments.length; to++)
                          SizedBox(
                            height: line,
                            width: 68,
                            child: from == to
                                ? Center(
                                    child: Text('–', style: TextStyle(color: context.colors.onSurfaceVariant)),
                                  )
                                : Padding(
                                    padding: const EdgeInsets.all(3),
                                    child: Semantics(
                                      button: true,
                                      label: 'Du filament ${from + 1} au filament ${to + 1} : ${purge.volumes[from][to].round()} mm³',
                                      excludeSemantics: true,
                                      onTap: () => _ask(nozzle, from, to),
                                      child: Material(
                                        color: context.colors.surfaceContainerHigh,
                                        borderRadius: BorderRadius.circular(10),
                                        clipBehavior: Clip.antiAlias,
                                        child: InkWell(
                                          onTap: () => _ask(nozzle, from, to),
                                          child: Center(
                                            child: Text(
                                              '${purge.volumes[from][to].round()}',
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                // As any setting that was changed.
                                                color: purge.byHand(from, to) ? context.colors.primary : null,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VolumeDialog extends StatefulWidget {
  const _VolumeDialog({required this.from, required this.to, required this.numbers, required this.value, required this.automatic});

  final FilamentSlot from, to;
  final (int, int) numbers;
  final double value, automatic;

  @override
  State<_VolumeDialog> createState() => _VolumeDialogState();
}

class _VolumeDialogState extends State<_VolumeDialog> {
  late final _text = TextEditingController(text: '${widget.value.round()}');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, double.tryParse(_text.text.replaceFirst(',', '.')));

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Row(
      spacing: 10,
      children: [
        FilamentDot(color: widget.from.color, label: '${widget.numbers.$1}'),
        const Icon(Icons.arrow_forward, size: 20),
        FilamentDot(color: widget.to.color, label: '${widget.numbers.$2}'),
      ],
    ),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _text,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Filament purgé', suffixText: 'mm³'),
          onSubmitted: (_) => _done(),
        ),
        const SizedBox(height: 10),
        Text('D’après les couleurs : ${widget.automatic.round()} mm³', style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant)),
      ],
    ),
    actions: [
      if ((widget.value - widget.automatic).abs() > .5) TextButton(onPressed: () => Navigator.pop(context, widget.automatic), child: const Text('Automatique')),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
      TextButton(onPressed: _done, child: const Text('Choisir')),
    ],
  );
}
