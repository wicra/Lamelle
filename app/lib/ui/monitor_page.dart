import 'package:material_ui/material_ui.dart';

import '../printer/control.dart';
import '../printer/link.dart';
import '../state/follow.dart';
import '../state/printers.dart';
import '../state/session.dart';
import '../state/spools.dart';
import 'camera_view.dart';
import 'control_panel.dart';
import 'logo.dart';
import 'print_parts.dart';
import 'print_sheet.dart';
import 'printer_files.dart';
import 'printer_widgets.dart';
import 'remedies_page.dart';
import 'widgets.dart';

/// A printer: what it does, what can be done by hand, and what it holds.
class MonitorPage extends StatefulWidget {
  const MonitorPage({super.key, required this.printer});

  final SavedPrinter printer;

  @override
  State<MonitorPage> createState() => _MonitorPageState();
}

class _MonitorPageState extends State<MonitorPage> with WidgetsBindingObserver {
  late final PrinterSession _session;
  late final PrintFollow _alarm = context.readStudio.follow;
  bool _camera = false;

  @override
  void initState() {
    super.initState();
    _session = PrinterSession(context.readStudio, widget.printer);
    _alarm.looking = widget.printer;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      setState(() => _camera = false);
      _session.sleep();
    } else if (state == AppLifecycleState.resumed) {
      _session.wake();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session.dispose();
    _alarm.looking = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.printer.name),
        actions: [
          ListenableBuilder(
            listenable: Listenable.merge([_session, _alarm]),
            builder: (context, _) {
              final on = _alarm.follows(widget.printer);
              if (!on && !(context.readStudio.device.goesOn && (_session.status?.active ?? false))) return const SizedBox.shrink();
              return IconButton(
                tooltip: on ? 'Ne plus me prévenir' : 'Me prévenir quand elle se termine ou s’arrête',
                isSelected: on,
                icon: const Icon(Icons.notifications_none),
                selectedIcon: Icon(Icons.notifications_active, color: context.colors.primary),
                onPressed: () => on ? _alarm.end(widget.printer) : context.readStudio.followPrint(widget.printer, _session.status),
              );
            },
          ),
          ListenableBuilder(
            listenable: _session,
            builder: (context, _) => switch (_session.status?.light) {
              null => const SizedBox.shrink(),
              final bool on => IconButton(
                tooltip: on ? 'Éteindre la lumière' : 'Allumer la lumière',
                isSelected: on,
                icon: const Icon(Icons.lightbulb_outline),
                selectedIcon: Icon(Icons.lightbulb, color: context.colors.primary),
                onPressed: _session.acting ? null : () => _session.act(() => _session.link.setLight(!on)),
              ),
            },
          ),
        ],
        bottom: TabBar(
          dividerColor: context.colors.outlineVariant,
          labelStyle: context.texts.titleSmall!.copyWith(fontWeight: FontWeight.w700),
          tabs: const [
            Tab(child: FitText('Suivi')),
            Tab(child: FitText('Contrôle')),
            Tab(child: FitText('Fichiers')),
          ],
        ),
      ),
      body: SafeArea(
        child: TabBarView(
          children: [
            ListenableBuilder(
              listenable: _session,
              builder: (_, _) => _Follow(session: _session, camera: _camera, onCamera: () => setState(() => _camera = true)),
            ),
            ListenableBuilder(
              listenable: _session,
              builder: (_, _) => ControlPanel(session: _session),
            ),
            PrinterFilesView(session: _session),
          ],
        ),
      ),
    ),
  );
}

class _Follow extends StatelessWidget {
  const _Follow({required this.session, required this.camera, required this.onCamera});

  final PrinterSession session;
  final bool camera;
  final VoidCallback onCamera;

  Future<void> _stop(BuildContext context) async {
    final sure = await confirm(context, 'L’impression en cours sera perdue.', title: 'Arrêter l’impression ?', yes: 'Arrêter', no: 'Continuer');
    if (sure ?? false) await session.stop(session.link.stop);
  }

  @override
  Widget build(BuildContext context) {
    final s = session.status, link = session.link, free = !session.acting;
    final paused = s?.state == PrinterState.paused;
    return PrinterList(
      children: [
        SessionTroubles(session: session),
        if (s != null) ...[
          if (s.camera) ...[
            if (camera)
              CameraView(link: link)
            else
              OutlinedButton.icon(onPressed: onCamera, icon: const Icon(Icons.videocam_outlined), label: const Text('Voir la caméra')),
            const SizedBox(height: 24),
          ],
          _Gauge(status: s),
          const SizedBox(height: 20),
          if (paused) _Paused(session: session),
          if (session.stopped && !s.active)
            Advice(
              text: 'La pièce avait un défaut ? L’app dit quoi changer avant de recommencer.',
              lines: null,
              kind: AdviceKind.idea,
              action: 'Trouver quoi faire',
              margin: const EdgeInsets.only(bottom: 16),
              onAction: () => openPage<void>(context, const FaultsPage()),
            ),
          if (s.active) ...[
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: free ? (paused ? session.resume : session.pause) : null,
                    icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                    label: FitText(paused ? 'Reprendre' : 'Pause'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: context.colors.error, minimumSize: const Size(0, 50)),
                    onPressed: free ? () => _stop(context) : null,
                    icon: const Icon(Icons.stop),
                    label: const FitText('Arrêter'),
                  ),
                ),
              ],
            ),
            if (link.ability<PartControl>() != null && s.parts.length > 1) ...[const SizedBox(height: 12), PartsButton(session: session)],
            const SizedBox(height: 20),
          ],
          HeatTiles(
            session: session,
            onTap: (nozzle) => openHeat(context, session, nozzle: nozzle),
          ),
          if (s.speed != null && s.active) ...[
            const SizedBox(height: 20),
            Text('Vitesse', style: context.texts.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final speed in PrintSpeed.values)
                  ChoiceChip(
                    label: Text(speed.label),
                    selected: s.speed == speed,
                    onSelected: (_) {
                      if (free && s.speed != speed) session.act(() => link.setSpeed(speed));
                    },
                  ),
              ],
            ),
          ],
        ],
      ],
    );
  }
}

/// Why it waits, as far as anybody knows, and what the rest of the print takes.
class _Paused extends StatelessWidget {
  const _Paused({required this.session});

  final PrinterSession session;

  @override
  Widget build(BuildContext context) {
    final s = session.status!, book = context.readStudio.spools, course = book.running(session.printer, s);
    final needs = [
      for (final place in course?.uses.keys ?? const <int>[])
        if (book.toCome(session.printer, place, s) case final double grams when grams >= 1)
          '${formatNumber(grams, 0)}\u00A0g${place == onlySpool ? '' : ' en ${placeName(place)}'}',
    ];
    final text = [
      if (session.relapsed)
        'Elle s’est remise en pause aussitôt : le problème est toujours là. Avant de reprendre, vérifiez la bobine et le fil : sans filament, la buse avance à vide et laisse un trou dans la pièce.'
      else if (!s.tellsWhy && s.problems.isEmpty)
        'Si cette pause ne vient pas de vous, regardez l’écran de l’imprimante : lui seul dit pourquoi. C’est souvent une bobine vide, ou un fil coincé.',
      if (needs.isNotEmpty) 'Il reste ${s.parts.any((p) => p.cancelled) ? 'au plus ' : ''}${needs.join(' et ')} à imprimer.',
    ].join(' ');
    return text.isEmpty
        ? const SizedBox.shrink()
        : Advice(text: text, lines: null, kind: session.relapsed ? AdviceKind.warning : AdviceKind.note, margin: const EdgeInsets.only(bottom: 16));
  }
}

/// How far the print is, and when it ends; what the printer does otherwise.
class _Gauge extends StatelessWidget {
  const _Gauge({required this.status});

  final PrinterStatus status;

  @override
  Widget build(BuildContext context) {
    final s = status;
    if (!s.active) {
      return Column(
        children: [
          SizedBox.square(
            dimension: 64,
            child: switch (s.state) {
              PrinterState.idle => Icon(Icons.check_circle_outline, size: 64, color: context.colors.tertiary),
              PrinterState.error => Icon(Icons.error_outline, size: 64, color: context.colors.error),
              _ => const LivingLogo(size: 64),
            },
          ),
          const SizedBox(height: 8),
          Text(s.activity ?? stateName(s.state), textAlign: TextAlign.center, style: context.texts.titleLarge),
        ],
      );
    }
    return Column(
      children: [
        SizedBox.square(
          dimension: 190,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CircularProgressIndicator(
                value: (s.progress ?? 0) / 100,
                strokeWidth: 12,
                strokeCap: StrokeCap.round,
                backgroundColor: context.colors.surfaceContainerHigh,
              ),
              Padding(
                padding: const EdgeInsets.all(26),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('${(s.progress ?? 0).floor()} %', style: context.texts.displaySmall!.copyWith(fontWeight: FontWeight.w700)),
                      if (s.state == PrinterState.paused) const Text('en pause') else if (s.remaining != null) Text('fin ${formatEnd(s.remaining!)}'),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (s.file != null)
          Text(
            s.file!.replaceFirst(RegExp(r'\.gcode$'), ''),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.texts.titleMedium!.copyWith(fontWeight: FontWeight.w700),
          ),
        const SizedBox(height: 4),
        Text(
          [
            ?s.activity,
            if (s.layer != null) 'couche ${s.layer}${s.totalLayers != null ? ' sur ${s.totalLayers}' : ''}',
            if (s.remaining != null) 'encore ${formatDuration(s.remaining!)}',
          ].join(' · '),
          textAlign: TextAlign.center,
          style: TextStyle(color: context.colors.onSurfaceVariant),
        ),
      ],
    );
  }
}
