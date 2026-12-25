import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../printer/link.dart';

/// The camera of the printer, as long as it is on the screen.
class CameraView extends StatefulWidget {
  const CameraView({super.key, required this.link});

  final PrinterLink link;

  @override
  State<CameraView> createState() => _CameraViewState();
}

class _CameraViewState extends State<CameraView> {
  StreamSubscription<Uint8List>? _pictures;
  Uint8List? _picture;
  String? _error;
  final _since = Stopwatch()..start();

  @override
  void initState() {
    super.initState();
    _listen();
  }

  void _listen() {
    _error = null;
    _pictures = widget.link.camera().listen(
      (picture) {
        // More often would only empty the battery.
        if (_picture != null && _since.elapsedMilliseconds < 120) return;
        _since.reset();
        setState(() => _picture = picture);
      },
      onError: (Object e) => _stop(e is PrinterException ? e.message : 'La caméra ne répond pas.'),
      onDone: () => _stop('La caméra s’est arrêtée.'),
      cancelOnError: true,
    );
  }

  void _stop(String why) {
    if (mounted && _error == null) setState(() => _error = why);
  }

  @override
  void dispose() {
    unawaited(_pictures?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(18),
    child: ColoredBox(
      color: Colors.black,
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: _error != null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                    TextButton(onPressed: () => setState(_listen), child: const Text('Réessayer')),
                  ],
                ),
              )
            : _picture == null
            ? const Center(child: CircularProgressIndicator())
            : InteractiveViewer(
                maxScale: 5,
                child: Image.memory(
                  _picture!,
                  gaplessPlayback: true,
                  fit: BoxFit.contain,
                  semanticLabel: 'Image de la caméra de l’imprimante',
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
      ),
    ),
  );
}
