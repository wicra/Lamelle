import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../printer/link.dart';
import '../state/printers.dart';
import '../state/sending.dart';
import '../state/studio.dart';
import 'widgets.dart';

/// Every plate goes to the memory of the printer. Nothing is printed: someone has to empty its plate between two of them.
class SendAllSheet extends StatefulWidget {
  const SendAllSheet({super.key});

  @override
  State<SendAllSheet> createState() => _SendAllSheetState();
}

class _SendAllSheetState extends State<SendAllSheet> {
  late final Studio _studio = context.readStudio;
  late final List<SavedPrinter> _printers = _studio.suitablePrinters;
  late SavedPrinter _printer = _printers.first;
  late final int _count = _studio.plates.filled.length;

  /// Which one is on its way, and how much of it. Null: none.
  ({int at, double? part})? _going;
  String? _error;

  @override
  void initState() {
    super.initState();
    _studio.watch.hold();
  }

  @override
  void dispose() {
    _studio.watch.release();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      _going = (at: 0, part: 0);
      _error = null;
    });
    final link = _printer.connect();
    try {
      final files = await _studio.everyPlate();
      if (files == null) throw const PrinterException('Un plateau a changé depuis sa découpe. Découpez-le à nouveau.');
      await _studio.send(
        _printer,
        link,
        files,
        progress: (at, part) {
          if (mounted) setState(() => _going = (at: at, part: part));
        },
      );
      unawaited(_studio.setPref('lastPrinter', _printer.key));
      _studio.notify('${files.length} fichiers envoyés. Lancez-les depuis « Fichiers », sur la page de l’imprimante.');
      if (mounted) Navigator.pop(context);
    } on PrinterException catch (e) {
      _error = e.message;
    } finally {
      unawaited(link.close());
      if (mounted) setState(() => _going = null);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    shrinkWrap: true,
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
    children: [
      Text('Envoyer les $_count plateaux', style: context.texts.titleLarge),
      const SizedBox(height: 6),
      Text(
        'Dans la mémoire de l’imprimante « ${_printer.name} ». Rien ne s’imprime tout de suite : vous lancerez chacun quand le plateau sera vide.',
        style: TextStyle(color: context.colors.onSurfaceVariant),
      ),
      if (_printers.length > 1)
        RadioGroup<SavedPrinter>(
          groupValue: _printer,
          onChanged: (value) {
            if (value != null && _going == null) setState(() => _printer = value);
          },
          child: Column(
            children: [
              for (final p in _printers)
                RadioListTile<SavedPrinter>(
                  contentPadding: EdgeInsets.zero,
                  value: p,
                  title: Text(p.name),
                  subtitle: Text(p.kind == PrinterKind.homeAssistant ? 'par Home Assistant' : p.host),
                ),
            ],
          ),
        ),
      const SizedBox(height: 16),
      if (_error case final String text)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(text, style: TextStyle(color: context.colors.error)),
        ),
      if (_going case (:final at, :final part)) ...[
        LinearProgressIndicator(value: part == null ? null : (at + part) / _count, minHeight: 8, borderRadius: BorderRadius.circular(4)),
        const SizedBox(height: 8),
        Text('Plateau ${at + 1} sur $_count · ${part == null ? 'l’imprimante le reçoit…' : '${(part * 100).round()}\u00A0%'}', textAlign: TextAlign.center),
      ] else
        FilledButton.icon(onPressed: _send, icon: const Icon(Icons.upload), label: Text(_error == null ? 'Tout envoyer' : 'Réessayer')),
    ],
  );
}
