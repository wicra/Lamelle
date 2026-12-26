import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/printer/link.dart';
import 'package:slicer_mobile/state/follow.dart';

PrinterStatus say(PrinterState state, {double progress = 50, int layer = 100, Duration? remaining, List<String> problems = const []}) =>
    PrinterStatus(state: state, progress: progress, layer: layer, totalLayers: 820, remaining: remaining, problems: problems);

void main() {
  const idle = PrinterState.idle, printing = PrinterState.printing, paused = PrinterState.paused, busy = PrinterState.busy;

  /// The titles told along these.
  List<String?> tell(PrintAlarm alarm, List<PrinterStatus> all) => [for (final s in all) alarm.hear(s)?.title];

  test('calls when the print waits, each time, and when it ends', () {
    final alarm = PrintAlarm();
    // Measuring the plate, a spool that ends, a try to go on without another one, then the end.
    expect(tell(alarm, [say(idle), say(busy), say(printing, progress: 0, layer: 0), say(printing, progress: 88, layer: 697)]), everyElement(isNull));
    expect(alarm.begun, isTrue);
    expect(tell(alarm, [say(paused, progress: 88, layer: 697), say(paused, progress: 88, layer: 697)]), ['Impression en pause', null]);
    expect(tell(alarm, [say(printing, progress: 88, layer: 697), say(paused, progress: 88, layer: 697)]), [null, 'Impression en pause']);
    expect(tell(alarm, [say(printing, progress: 99, layer: 818), say(busy), say(idle, progress: 100)]), [null, null, 'Impression terminée']);
    expect(alarm.over, isTrue);
  });

  test('gives the reason when the printer does, even late', () {
    final alarm = PrintAlarm()..hear(say(printing));
    const empty = 'Il n’y a plus de filament.';
    expect(alarm.hear(say(paused))!.text, contains('bobine vide'));
    expect(alarm.hear(say(paused, problems: [empty])), (title: 'L’imprimante a besoin de vous', text: empty));
    expect(alarm.hear(say(paused, problems: [empty])), isNull, reason: 'already told');
    alarm.hear(say(printing));
    expect(alarm.hear(say(paused, problems: [empty])), (title: 'Impression en pause', text: empty));
  });

  test('does not tell the user what they just did', () {
    final alarm = PrintAlarm()..hear(say(printing));
    alarm.expect();
    expect(alarm.hear(say(printing)), isNull);
    alarm.expect();
    expect(alarm.hear(say(paused)), isNull);
    alarm
      ..hear(say(printing))
      ..expect();
    expect(alarm.hear(say(idle)), isNull);
    expect(alarm.over, isTrue);
  });

  test('tells a print that stops too early, and an error', () {
    final alarm = PrintAlarm()..hear(say(printing, progress: 42.7));
    expect(alarm.hear(say(idle))!.text, contains('42\u00A0%'));
    final other = PrintAlarm()..hear(say(printing, progress: 96, remaining: const Duration(minutes: 1)));
    expect(other.hear(say(idle))!.title, 'Impression terminée');
    final third = PrintAlarm();
    expect(third.hear(say(PrinterState.error, problems: ['La buse ne chauffe pas.']))!.text, 'La buse ne chauffe pas.');
    expect(third.over, isTrue);
  });

  test('a printer that never begins is not a print that ends', () {
    final alarm = PrintAlarm();
    expect(tell(alarm, [say(idle), say(busy), say(idle)]), everyElement(isNull));
    expect((alarm.begun, alarm.over), (false, false));
  });
}
