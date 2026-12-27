import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../printer/centauri2_words.dart';
import '../printer/control.dart';
import '../printer/link.dart';
import '../state/session.dart';
import 'printer_widgets.dart';
import 'widgets.dart';

/// To heat before a filament is changed, or before a print: the temperatures of the usual Elegoo profile of each type.
const usualHeat = <String, ({int nozzle, int bed})>{
  'PLA': (nozzle: 210, bed: 60),
  'PETG': (nozzle: 250, bed: 70),
  'ABS': (nozzle: 270, bed: 90),
  'TPU': (nozzle: 225, bed: 35),
};

/// Everything a printer can be asked by hand. What it cannot do, or not now, is not shown.
class ControlPanel extends StatelessWidget {
  const ControlPanel({super.key, required this.session});

  final PrinterSession session;

  @override
  Widget build(BuildContext context) {
    final s = session.status, link = session.link;
    final idle = s?.state == PrinterState.idle;
    return PrinterList(
      children: [
        SessionTroubles(session: session),
        if (s != null) ...[
          _State(status: s),
          HeatTiles(
            session: session,
            onTap: (nozzle) => openHeat(context, session, nozzle: nozzle),
          ),
          const SizedBox(height: 14),
          if (link.ability<HeatControl>() case final heat? when idle || s.active) _Preheat(session: session, heat: heat),
          if (link.ability<FanControl>() case final fans? when s.fans.isNotEmpty && s.state != PrinterState.error) _Fans(session: session, control: fans),
          if (link.ability<MotionControl>() case final motion? when idle) _Motion(session: session, control: motion),
          if (session.changer.trays.isNotEmpty) _Spools(session: session),
          if (session.changer.trays.isNotEmpty && link.ability<SpoolControl>() != null) _Trial(session: session),
          if (link.ability<CheckControl>() case final checks? when idle) _Checks(session: session, control: checks),
          if (!idle && (link.ability<MotionControl>() != null || link.ability<CheckControl>() != null))
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
              child: Text(
                'Les déplacements et l’entretien reviennent quand l’imprimante a fini.',
                style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant),
              ),
            ),
          if (link.ability<EmergencyControl>() case final emergency?)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: context.colors.error, minimumSize: const Size(0, 50)),
              // Even while something else is on its way.
              onPressed: () async {
                final sure = await confirm(
                  context,
                  'Les moteurs et le chauffage s’arrêtent aussitôt. Une impression en cours est perdue, et il faut ensuite redémarrer l’imprimante.',
                  title: 'Tout couper ?',
                  yes: 'Tout couper',
                  no: 'Annuler',
                );
                if (sure ?? false) await session.stop(emergency.stopAtOnce, first: true);
              },
              icon: const Icon(Icons.dangerous_outlined),
              label: const FitText('Arrêt d’urgence'),
            ),
        ],
      ],
    );
  }
}

/// What it does now, in one line.
class _State extends StatelessWidget {
  const _State({required this.status});

  final PrinterStatus status;

  @override
  Widget build(BuildContext context) {
    final s = status;
    final color = switch (s.state) {
      PrinterState.idle => context.colors.tertiary,
      PrinterState.error => context.colors.error,
      _ => context.colors.primary,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 18,
            child: s.state == PrinterState.busy || (s.active && s.activity != null)
                ? const CircularProgressIndicator(strokeWidth: 2.5)
                : Icon(Icons.circle, size: 11, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              [if (s.state != PrinterState.paused) s.activity ?? stateName(s.state), if (s.active) ?describePrint(s)].join(' · '),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

// ---- Heat

Future<void> openHeat(BuildContext context, PrinterSession session, {required bool nozzle}) =>
    openSheet<void>(context, _HeatSheet(session: session, nozzle: nozzle));

class _HeatSheet extends StatefulWidget {
  const _HeatSheet({required this.session, required this.nozzle});

  final PrinterSession session;
  final bool nozzle;

  @override
  State<_HeatSheet> createState() => _HeatSheetState();
}

class _HeatSheetState extends State<_HeatSheet> {
  late final _heat = widget.session.link.ability<HeatControl>()!;
  late final double _most = (widget.nozzle ? _heat.maxNozzle : _heat.maxBed).toDouble();
  late double _value = _target > 0 ? _target : _usual('PLA').toDouble();

  double get _target => (widget.nozzle ? widget.session.status?.nozzleTarget : widget.session.status?.bedTarget) ?? 0;
  int _usual(String type) => widget.nozzle ? usualHeat[type]!.nozzle : usualHeat[type]!.bed;

  void _ask(int degrees) {
    closePage(context);
    widget.session.act(() => widget.nozzle ? _heat.heat(nozzle: degrees) : _heat.heat(bed: degrees));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session.status!, now = widget.nozzle ? s.nozzle : s.bed;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      children: [
        Text(widget.nozzle ? 'Température de la buse' : 'Température du plateau', style: context.texts.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Text(
          [if (now != null) '${formatNumber(now, 0)} °C maintenant', if (s.active) 'une impression est en cours'].join(' · '),
          style: TextStyle(color: context.colors.onSurfaceVariant),
        ),
        const SizedBox(height: 14),
        SlideField(name: 'Température visée', unit: '°C', value: _value, max: _most, digits: 0, onChanged: (v) => setState(() => _value = v)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final type in usualHeat.keys)
              ChoiceChip(
                label: Text('$type ${_usual(type)}'),
                showCheckmark: false,
                selected: _value.round() == _usual(type),
                onSelected: (_) => setState(() => _value = _usual(type).toDouble()),
              ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            if (_target > 0) ...[
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
                  onPressed: () => _ask(0),
                  child: const FitText('Éteindre'),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              flex: 2,
              child: FilledButton(onPressed: _value > 0 ? () => _ask(_value.round()) : null, child: FitText('Chauffer à ${formatNumber(_value, 0)} °C')),
            ),
          ],
        ),
      ],
    );
  }
}

class _Preheat extends StatelessWidget {
  const _Preheat({required this.session, required this.heat});

  final PrinterSession session;
  final HeatControl heat;

  @override
  Widget build(BuildContext context) {
    final s = session.status!, free = !session.acting;
    final heating = (s.nozzleTarget ?? 0) > 0 || (s.bedTarget ?? 0) > 0;
    // A print decides of its own heat.
    if (s.active) return const SizedBox.shrink();
    return ControlCard(
      title: 'Préchauffer pour',
      trailing: heating ? TextButton(onPressed: free ? () => session.act(() => heat.heat(nozzle: 0, bed: 0)) : null, child: const Text('Tout éteindre')) : null,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final MapEntry(key: type, value: (:nozzle, :bed)) in usualHeat.entries)
              ChoiceChip(
                label: Text(type, semanticsLabel: '$type : buse à $nozzle °C, plateau à $bed °C'),
                tooltip: 'Buse à $nozzle °C, plateau à $bed °C',
                showCheckmark: false,
                selected: s.nozzleTarget == nozzle && s.bedTarget == bed,
                onSelected: free ? (_) => session.act(() => heat.heat(nozzle: nozzle, bed: bed)) : null,
              ),
          ],
        ),
      ],
    );
  }
}

// ---- Fans

class _Fans extends StatefulWidget {
  const _Fans({required this.session, required this.control});

  final PrinterSession session;
  final FanControl control;

  @override
  State<_Fans> createState() => _FansState();
}

class _FansState extends State<_Fans> {
  /// What the finger chose, until the printer says the same or some time has passed: it needs a moment.
  final _wanted = <PrinterFan, ({int power, DateTime until})>{};

  double _power(PrinterFan fan) {
    final told = widget.session.status!.fans[fan]!, wanted = _wanted[fan];
    if (wanted != null && ((told - wanted.power).abs() <= 1 || DateTime.now().isAfter(wanted.until))) _wanted.remove(fan);
    return (_wanted[fan]?.power ?? told).toDouble();
  }

  void _want(PrinterFan fan, double power) => _wanted[fan] = (power: power.round(), until: DateTime.now().add(const Duration(seconds: 8)));

  @override
  Widget build(BuildContext context) => ControlCard(
    title: 'Ventilation',
    padding: const EdgeInsets.fromLTRB(16, 4, 14, 10),
    children: [
      for (final fan in widget.session.status!.fans.keys)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: SlideField(
            name: 'Ventilateur : ${fan.label}',
            label: fan.label,
            labelWidth: 76,
            unit: '%',
            digits: 0,
            value: _power(fan),
            max: 100,
            onChanged: (v) => setState(() => _want(fan, v)),
            onDone: (v) {
              setState(() => _want(fan, v));
              widget.session.act(() => widget.control.setFan(fan, v.round()));
            },
          ),
        ),
    ],
  );
}

// ---- Movements

class _Motion extends StatefulWidget {
  const _Motion({required this.session, required this.control});

  final PrinterSession session;
  final MotionControl control;

  @override
  State<_Motion> createState() => _MotionState();
}

class _MotionState extends State<_Motion> {
  static const _steps = [.1, 1.0, 10.0, 30.0];
  double _step = 10;

  Future<void> _home() async {
    final sure = await confirm(
      context,
      'La tête et le plateau vont bouger pour retrouver leur origine. Rien ne doit se trouver sur leur passage.',
      title: 'Le plateau est-il vide ?',
      yes: 'Il est vide',
      no: 'Annuler',
    );
    if (sure ?? false) await widget.session.act(widget.control.home);
  }

  void _move(MotionAxis axis, double distance) {
    // The nozzle does not go into the plate.
    final height = axis == MotionAxis.z ? widget.session.status!.position[axis] : null;
    final asked = height == null ? distance : max(distance, -height);
    if (asked.abs() < .001) return context.readStudio.notify('La buse est déjà au niveau du plateau.');
    widget.session.act(() => widget.control.move(axis, asked));
  }

  Widget _arrow(IconData icon, String name, VoidCallback onTap) => IconButton.filledTonal(
    tooltip: name,
    constraints: const BoxConstraints.tightFor(width: 48, height: 48),
    onPressed: widget.session.acting ? null : onTap,
    icon: Icon(icon),
  );

  @override
  Widget build(BuildContext context) {
    final s = widget.session.status!, quiet = context.colors.onSurfaceVariant;
    final ready = s.homed == null || s.homed!.length == MotionAxis.values.length;
    if (!ready) {
      return ControlCard(
        title: 'Déplacements',
        children: [
          Text('L’imprimante doit d’abord retrouver l’origine de ses axes.', style: TextStyle(color: quiet)),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: widget.session.acting ? null : _home,
            icon: const Icon(Icons.home_outlined),
            label: const FitText('Prise d’origine'),
          ),
        ],
      );
    }
    // The arrows show where what moves goes.
    final lifts = widget.control.plateLifts, moved = lifts ? 'le plateau' : 'la tête', up = lifts ? -_step : _step;
    return ControlCard(
      title: 'Déplacements',
      trailing: s.position.isEmpty
          ? null
          : Text(
              [for (final MapEntry(key: axis, value: at) in s.position.entries) '${axis.name.toUpperCase()} ${formatNumber(at)}'].join('   '),
              style: TextStyle(fontSize: 12.5, color: quiet, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            Column(
              children: [
                _arrow(Icons.arrow_upward, 'Vers le fond', () => _move(MotionAxis.y, _step)),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _arrow(Icons.arrow_back, 'Vers la gauche', () => _move(MotionAxis.x, -_step)),
                    const SizedBox(width: 2),
                    IconButton(
                      tooltip: 'Prise d’origine',
                      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                      onPressed: widget.session.acting ? null : _home,
                      icon: const Icon(Icons.home_outlined),
                    ),
                    const SizedBox(width: 2),
                    _arrow(Icons.arrow_forward, 'Vers la droite', () => _move(MotionAxis.x, _step)),
                  ],
                ),
                _arrow(Icons.arrow_downward, 'Vers l’avant', () => _move(MotionAxis.y, -_step)),
              ],
            ),
            Column(
              children: [
                _arrow(Icons.keyboard_double_arrow_up, 'Monter $moved', () => _move(MotionAxis.z, up)),
                SizedBox(
                  height: 48,
                  child: Center(
                    child: Text(lifts ? 'Plateau' : 'Tête', style: TextStyle(fontSize: 13, color: quiet)),
                  ),
                ),
                _arrow(Icons.keyboard_double_arrow_down, 'Descendre $moved', () => _move(MotionAxis.z, -up)),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        SegmentedButton<double>(
          showSelectedIcon: false,
          segments: [for (final step in _steps) ButtonSegment(value: step, label: FitText('${formatNumber(step)} mm'))],
          selected: {_step},
          onSelectionChanged: (chosen) => setState(() => _step = chosen.single),
        ),
      ],
    );
  }
}

// ---- Spools

class _Spools extends StatelessWidget {
  const _Spools({required this.session});

  final PrinterSession session;

  @override
  Widget build(BuildContext context) {
    final changer = session.changer, control = session.link.ability<SpoolControl>(), book = context.readStudio.spools;
    return ControlCard(
      title: 'Bobines',
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      children: [
        ListenableBuilder(
          listenable: book,
          builder: (context, _) => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, tray) in changer.trays.indexed)
                Expanded(
                  child: SpoolPlace(
                    index: i,
                    tray: tray,
                    selected: changer.loaded == i,
                    note: changer.loaded == i ? 'dans la buse' : null,
                    left: book.left(session.printer, i, tray, session.status),
                    onTap: control != null
                        ? () => openSheet<void>(context, _SpoolSheet(session: session, control: control, place: i), height: .8)
                        : tray.isEmpty
                        ? null
                        : () => askSpool(context, session.printer, i, tray, session.status),
                  ),
                ),
            ],
          ),
        ),
        // Without this, nothing says that a place can be touched.
        if (control == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 2, 6, 6),
            child: Text(
              'Touchez une bobine pour noter ce qu’il en reste.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant),
            ),
          ),
        if ((changer.refill, control) case (final bool refill, final SpoolControl control))
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            title: const Text('Enchaîner les bobines identiques'),
            subtitle: const Text('Quand une bobine se termine, l’impression continue avec une autre du même filament.'),
            value: refill,
            onChanged: session.acting ? null : (value) => session.act(() => control.setRefill(value)),
          ),
      ],
    );
  }
}

/// A place of the changer: its filament to the nozzle and back, and what it is.
class _SpoolSheet extends StatefulWidget {
  const _SpoolSheet({required this.session, required this.control, required this.place});

  final PrinterSession session;
  final SpoolControl control;
  final int place;

  @override
  State<_SpoolSheet> createState() => _SpoolSheetState();
}

class _SpoolSheetState extends State<_SpoolSheet> {
  Tray get _tray => widget.session.changer.trays[widget.place];
  late final Map<String, List<String>> _filaments = spoolNames;
  late String _type = _filaments.containsKey(_tray.type) ? _tray.type : _filaments.keys.first;
  late String _name = _filaments[_type]!.contains(_tray.name) ? _tray.name : _filaments[_type]!.first;
  late Color _color = trayColor(_tray) ?? parseColor(spoolColors.first);

  void _ask(Future<void> Function() action) {
    closePage(context);
    widget.session.act(action);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final place = widget.place, session = widget.session, tray = _tray, state = session.status?.state;
      final loaded = session.changer.loaded == place;
      final idle = state == PrinterState.idle, free = !session.acting && (idle || state == PrinterState.paused);
      final same = _name == tray.name && formatColor(_color) == tray.color.toUpperCase();
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        children: [
          Row(
            children: [
              FilamentDot(size: 44, label: 'A${place + 1}', color: trayColor(tray) ?? context.colors.surfaceContainerHigh),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Emplacement A${place + 1}', style: context.texts.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
                    Text(
                      [tray.isEmpty ? 'vide' : (tray.name.isEmpty ? tray.type : tray.name), if (loaded) 'dans la buse'].join(' · '),
                      style: TextStyle(color: context.colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (!tray.isEmpty) ...[
            ListenableBuilder(
              listenable: context.readStudio.spools,
              builder: (context, _) {
                final left = context.readStudio.spools.left(session.printer, place, tray, session.status);
                return Row(
                  children: [
                    Icon(Icons.scale_outlined, size: 20, color: context.colors.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(child: Text(left == null ? 'Quantité non notée' : 'Reste ${formatSpool(left)}')),
                    TextButton(
                      onPressed: () => askSpool(context, session.printer, place, tray, session.status),
                      child: Text(left == null ? 'Noter le reste' : 'Corriger'),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              onPressed: free ? () => _ask(() => loaded ? widget.control.unload(place) : widget.control.load(place)) : null,
              icon: Icon(loaded ? Icons.eject_outlined : Icons.vertical_align_bottom),
              label: FitText(loaded ? 'Retirer de la buse' : 'Charger dans la buse'),
            ),
            const SizedBox(height: 6),
            Text(
              free ? 'La buse chauffe, et cela prend quelques minutes.' : 'Possible quand l’imprimante est prête ou en pause.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant),
            ),
            const SizedBox(height: 18),
          ],
          Text('Ce qu’il contient', style: context.texts.titleSmall!.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final type in _filaments.keys)
                ChoiceChip(
                  label: Text(type),
                  showCheckmark: false,
                  selected: _type == type,
                  onSelected: (_) => setState(() {
                    _type = type;
                    _name = _filaments[type]!.first;
                  }),
                ),
            ],
          ),
          if (_filaments[_type]!.length > 1) ...[
            const SizedBox(height: 10),
            Text('Sorte de $_type', style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final name in _filaments[_type]!)
                  ChoiceChip(label: Text(name), showCheckmark: false, selected: _name == name, onSelected: (_) => setState(() => _name = name)),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Text('Couleur', style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant)),
          const SizedBox(height: 4),
          Wrap(
            children: [
              for (final swatch in {if (trayColor(tray) case final Color own) formatColor(own), ...spoolColors})
                DotButton(
                  color: parseColor(swatch),
                  name: 'Couleur $swatch',
                  size: 34,
                  selected: parseColor(swatch) == _color,
                  onTap: () => setState(() => _color = parseColor(swatch)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: idle && !session.acting && !same ? () => _ask(() => widget.control.describe(place, _name, formatColor(_color))) : null,
            child: const FitText('Enregistrer sur l’imprimante'),
          ),
        ],
      );
    },
  );
}

// ---- Whether every spool feeds

/// Tries every place of the changer, before a print of several hours finds out that one of them does not feed.
class _Trial extends StatelessWidget {
  const _Trial({required this.session});

  final PrinterSession session;

  static (IconData, String) _words(TrayTrial trial) => switch (trial) {
    TrayTrial.waiting => (Icons.more_horiz, 'attend son tour'),
    TrayTrial.loading => (Icons.sync, 'en route vers la buse…'),
    TrayTrial.good => (Icons.check_circle_outline, 'passe bien'),
    TrayTrial.secondTry => (Icons.check_circle_outline, 'passe, mais au deuxième essai : regardez si la bobine tourne librement'),
    TrayTrial.empty => (Icons.remove, 'vide'),
    TrayTrial.skipped => (Icons.help_outline, 'pas essayé : le précédent a bloqué l’imprimante'),
    TrayTrial.notFed => (
      Icons.error_outline,
      'n’arrive pas à la tête. Retirez le filament, coupez le bout bien droit, puis remettez-le jusqu’à ce que le Canvas le prenne',
    ),
    TrayTrial.notTaken => (
      Icons.error_outline,
      'arrive à la tête, mais elle ne le prend pas. Coupez le bout bien droit ; si cela recommence, la buse est peut-être bouchée',
    ),
    TrayTrial.notOut => (Icons.error_outline, 'ne ressort pas de la tête. Tirez le filament à la main, puis coupez le bout'),
    TrayTrial.fault => (Icons.error_outline, 'n’a pas pu être essayé : l’imprimante a signalé un autre problème'),
    TrayTrial.silent => (Icons.error_outline, 'pas de réponse de l’imprimante'),
  };

  @override
  Widget build(BuildContext context) {
    final trial = session.trial, running = trial?.running ?? false, quiet = context.colors.onSurfaceVariant;
    final idle = session.status?.state == PrinterState.idle;
    return ControlCard(
      title: 'Tester le Canvas',
      children: [
        Text(
          running
              ? 'Un filament après l’autre va jusqu’à la buse, puis en ressort.${session.trialNeedsPhone ? ' Gardez cette page ouverte.' : ''}'
              : trial == null
              ? 'Chaque filament va jusqu’à la buse, puis en ressort, environ une minute chacun. Vous savez avant d’imprimer si toutes les couleurs passent.'
              : trial.passed
              ? 'Au dernier test, toutes les bobines sont passées.'
              : 'Au dernier test, tout n’est pas passé :',
          style: TextStyle(color: quiet),
        ),
        const SizedBox(height: 8),
        for (final MapEntry(key: place, value: result) in (trial?.trays ?? const <int, TrayTrial>{}).entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FilamentDot(
                  size: 24,
                  label: 'A${place + 1}',
                  color: trayColor(session.changer.trays.elementAtOrNull(place)) ?? context.colors.surfaceContainerHigh,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Padding(padding: const EdgeInsets.only(top: 2), child: Text(_words(result).$2)),
                ),
                const SizedBox(width: 8),
                if (result == TrayTrial.loading)
                  const Padding(
                    padding: EdgeInsets.all(3),
                    child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
                  )
                else
                  Icon(
                    _words(result).$1,
                    color: result.passed
                        ? context.colors.tertiary
                        : result.failed
                        ? context.colors.error
                        : quiet,
                  ),
              ],
            ),
          ),
        const SizedBox(height: 6),
        FilledButton.tonalIcon(
          onPressed: idle && !running && !session.acting ? session.tryChanger : null,
          icon: const Icon(Icons.playlist_add_check),
          label: FitText(trial == null ? 'Tester toutes les bobines' : 'Tester de nouveau'),
        ),
        if (!idle && !running)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Possible quand l’imprimante est prête.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: quiet),
            ),
          ),
      ],
    );
  }
}

// ---- What it measures by itself

class _Checks extends StatelessWidget {
  const _Checks({required this.session, required this.control});

  final PrinterSession session;
  final CheckControl control;

  static const _names = {
    PrinterCheck.plate: (Icons.grid_4x4, 'Mesurer le plateau', 'Quand la première couche accroche mal, ou après avoir changé de plateau.'),
    PrinterCheck.vibration: (Icons.graphic_eq, 'Compenser les vibrations', 'Contre les échos sur les angles, ou après avoir déplacé l’imprimante.'),
    PrinterCheck.heating: (Icons.thermostat, 'Régler le chauffage', 'Quand la température de la buse n’est pas stable.'),
    PrinterCheck.all: (Icons.checklist, 'Contrôle complet', 'Les trois à la suite.'),
  };

  @override
  Widget build(BuildContext context) => ControlCard(
    title: 'Entretien',
    padding: const EdgeInsets.only(top: 6, bottom: 6),
    children: [
      for (final MapEntry(key: what, value: (icon, name, use)) in _names.entries)
        ListTile(
          leading: Icon(icon),
          title: Text(name),
          subtitle: Text(use),
          enabled: !session.acting,
          onTap: () async {
            final sure = await confirm(
              context,
              'La tête et le plateau vont bouger et chauffer, pendant plusieurs minutes. Le plateau doit être vide.',
              title: '$name ?',
              yes: 'Il est vide, commencer',
              no: 'Annuler',
            );
            if (sure ?? false) await session.act(() => control.check(what));
          },
        ),
    ],
  );
}
