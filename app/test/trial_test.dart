import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/printer/centauri2.dart';
import 'package:slicer_mobile/printer/control.dart';
import 'package:slicer_mobile/state/trial.dart';

import 'fake_centauri.dart';

/// The trial of the Canvas that the phone leads itself.
void main() {
  late FakeCentauri printer;
  late Centauri2 link;
  setUp(() async {
    printer = FakeCentauri();
    await printer.open();
    link = printer.link(serial: 'SN1');
  });
  tearDown(() async {
    await link.close();
    await printer.close();
  });

  Future<ChangerTrial> run({void Function(ChangerRun run)? told}) async {
    late final ChangerRun run;
    run = ChangerRun(link, () => told?.call(run), pace: const Duration(milliseconds: 1));
    await run.run();
    return run.trial;
  }

  test('every place that holds something goes to the nozzle, and the last one comes back', () async {
    final seen = <TrayTrial?>[];
    final trial = await run(told: (run) => seen.add(run.trial.trays[0]));
    expect(trial.trays, {0: TrayTrial.good, 1: TrayTrial.good, 2: TrayTrial.empty, 3: TrayTrial.good});
    expect((trial.passed, trial.running), (true, false));
    expect(seen, containsAllInOrder([TrayTrial.waiting, TrayTrial.loading, TrayTrial.good]));
    // The one that was there first goes out before.
    expect(printer.commands.map((c) => c['method']).where((m) => m == 2001 || m == 2002), [2002, 2001, 2001, 2001, 2002]);
    expect(printer.trays.any((t) => t['status'] == 2), isFalse);
    expect(printer.heat['extruder'], 0, reason: 'nobody left the nozzle hot');
  });

  test('a place that fails is tried twice, and does not hide the others', () async {
    printer.jams.addAll({0: 1, 1: 2});
    final trial = await run();
    expect(trial.trays, {0: TrayTrial.secondTry, 1: TrayTrial.notFed, 2: TrayTrial.empty, 3: TrayTrial.good});
    expect(trial.passed, isFalse);
  });

  test('what comes and does nothing is not a success', () async {
    printer.refusals[2001] = 1009;
    final trial = await run();
    expect(trial.trays.values, [TrayTrial.fault, TrayTrial.fault, TrayTrial.empty, TrayTrial.fault]);
  });

  test('stops where it is when the user leaves', () async {
    final trial = await run(
      told: (run) {
        if (run.trial.trays[0] == TrayTrial.good) run.leave();
      },
    );
    expect(trial.trays, {0: TrayTrial.good, 1: TrayTrial.skipped, 2: TrayTrial.empty, 3: TrayTrial.skipped});
  });
}
