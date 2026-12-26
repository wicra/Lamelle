import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'brand.dart';
import 'engine/engine.dart';
import 'platform.dart';
import 'state/studio.dart';
import 'ui/about.dart';
import 'ui/home.dart';
import 'ui/logo.dart';
import 'ui/theme.dart';
import 'ui/welcome.dart';
import 'ui/widgets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerEngineLicenses();
  runApp(SlicerApp(start: () => startStudio(Platform.isAndroid || Platform.isIOS ? PhoneDevice() : DesktopDevice())));
}

/// Changes with each update of the printer profiles: they are then unpacked again.
const _resources = 'assets/engine/resources.zip';

Future<Studio> startStudio(Device device) async {
  final folders = await device.folders();
  final target = Directory('${folders.data}/engine');
  final stamp = File('${folders.data}/engine.stamp');
  final archive = await rootBundle.load(_resources);
  final bytes = archive.buffer.asUint8List(archive.offsetInBytes, archive.lengthInBytes);
  final version = await Isolate.run(() => md5.convert(bytes).toString()); // large: the first screen would stand still
  String? zip;
  if (!stamp.existsSync() || stamp.readAsStringSync() != version) {
    if (target.existsSync()) await target.delete(recursive: true);
    await target.create(recursive: true);
    zip = '${folders.cache}/resources.zip';
    await File(zip).writeAsBytes(bytes);
  }
  for (final path in ['${folders.data}/presets', '${folders.cache}/slicing']) {
    await Directory(path).create(recursive: true);
  }
  final engine = await NativeEngine.start(
    library: folders.library,
    resources: target.path,
    data: '${folders.data}/presets',
    temp: '${folders.cache}/slicing',
    unpack: zip,
  );
  if (zip != null) {
    await stamp.writeAsString(version, flush: true);
    await File(zip).delete();
  }
  final studio = Studio(engine, device, folders);
  await studio.open();
  return studio;
}

class SlicerApp extends StatefulWidget {
  const SlicerApp({super.key, required this.start});

  final Future<Studio> Function() start;

  @override
  State<SlicerApp> createState() => _SlicerAppState();
}

class _SlicerAppState extends State<SlicerApp> with WidgetsBindingObserver {
  Studio? _studio;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  Future<void> _start() async {
    try {
      final studio = await widget.start();
      if (mounted) setState(() => _studio = studio);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden) unawaited(_studio?.remember() ?? Future.value());
  }

  /// Another app needs room, or this one is not on the screen any more: Android stops the largest first.
  @override
  void didHaveMemoryPressure() => unawaited(_studio?.lighten() ?? Future.value());

  @override
  void didChangePlatformBrightness() => unawaited(_studio?.followTheme() ?? Future.value());

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final studio = _studio;
    if (studio == null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: appTheme(ThemeChoice.dark),
        builder: (_, child) => _Room(child: child!),
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: _error == null
                  ? const Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // As much above as below: the logo is in the middle, where Android has drawn it.
                        SizedBox(height: 48),
                        LivingLogo.opening(),
                        SizedBox(
                          height: 48,
                          child: Align(alignment: Alignment.bottomCenter, child: Text('Préparation du moteur…')),
                        ),
                      ],
                    )
                  : SelectableText('Le moteur n’a pas pu démarrer.\n\n$_error', textAlign: TextAlign.center),
            ),
          ),
        ),
      );
    }
    return StudioScope(
      studio: studio,
      child: Builder(
        builder: (context) => MaterialApp(
          title: appName,
          debugShowCheckedModeBanner: false,
          locale: const Locale('fr'),
          supportedLocales: const [Locale('fr')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (_, child) => _Room(
            // Small messages are told by the outermost Scaffold: here, no page or sheet hides them. The name of their cross needs an Overlay.
            child: Overlay.wrap(
              child: Scaffold(
                backgroundColor: Colors.transparent,
                resizeToAvoidBottomInset: false,
                body: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.6, child: child!),
              ),
            ),
          ),
          theme: appTheme(context.studio.look),
          home: context.studio.firstRun ? const WelcomePage() : const HomePage(),
        ),
      ),
    );
  }
}

/// Android gives a screen without any size for a moment when it makes it again, which some layouts refuse.
/// The pages keep their state: this always builds the same widgets.
class _Room extends StatelessWidget {
  const _Room({required this.child});

  final Widget child;

  static const _least = Size(320, 480);

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context), none = media.size.isEmpty;
    // The plate has no bar at its top to tell the phone the colour of its own.
    return AnnotatedRegion(
      value: Theme.of(context).appBarTheme.systemOverlayStyle!,
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: none ? _least.width : null,
        maxWidth: none ? _least.width : null,
        minHeight: none ? _least.height : null,
        maxHeight: none ? _least.height : null,
        child: MediaQuery(
          data: none ? media.copyWith(size: _least) : media,
          child: child,
        ),
      ),
    );
  }
}
