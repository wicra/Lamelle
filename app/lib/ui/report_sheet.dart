import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/troubles.dart';
import 'widgets.dart';

/// Tells a problem to those who make the app: a ticket already written on GitHub, or the whole report to share another way.
class ReportSheet extends StatefulWidget {
  const ReportSheet({super.key});

  @override
  State<ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<ReportSheet> {
  final _words = TextEditingController();
  late final Future<Ticket> _ticket = _prepare();

  /// The user can always write, even when the app knows nothing to add.
  Future<Ticket> _prepare() async {
    try {
      return await context.readStudio.troubles.ticket();
    } catch (e) {
      debugPrint('Ticket: $e');
      return const Ticket(title: '', report: '');
    }
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _send(Ticket ticket) async {
    final studio = context.readStudio;
    // The app of GitHub, if it opens instead of the browser, may show an empty page.
    await Clipboard.setData(ClipboardData(text: [if (_words.text.trim().isNotEmpty) _words.text.trim(), ticket.report].join('\n\n')));
    final shown = await studio.run(() => studio.device.browse(ticket.page(_words.text))) ?? false;
    if (!mounted) return;
    if (!shown) return studio.notify('Aucun navigateur sur ce téléphone. Le rapport est copié.', error: true);
    Navigator.pop(context);
    studio.notify('Validez le ticket sur la page de GitHub. Si elle est vide, collez-y le rapport : il est copié.');
  }

  @override
  Widget build(BuildContext context) {
    final quiet = TextStyle(color: context.colors.onSurfaceVariant);
    return FutureBuilder(
      future: _ticket,
      builder: (context, reply) {
        final ticket = reply.data;
        return ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          children: [
            Text('Signaler un problème', style: context.texts.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text('Un ticket déjà rempli s’ouvre sur GitHub, où se corrige l’app. Il faut un compte, et tout le monde pourra le lire.', style: quiet),
            const SizedBox(height: 16),
            TextField(
              controller: _words,
              minLines: 2,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Que faisiez-vous ?', hintText: 'Je tournais une grande pièce, et l’image est restée figée.'),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: ticket == null ? null : () => _send(ticket),
              icon: const Icon(Icons.open_in_new),
              label: const Text('Écrire le ticket'),
            ),
            const SizedBox(height: 8),
            TextButton(onPressed: context.readStudio.troubles.share, child: const Text('Partager le rapport complet autrement')),
            const SizedBox(height: 12),
            Text('Ce que l’app y ajoute', style: context.texts.titleSmall),
            const SizedBox(height: 6),
            if (ticket == null)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              Text(
                ticket.report.trimRight(),
                style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: context.colors.onSurfaceVariant),
              ),
          ],
        );
      },
    );
  }
}
