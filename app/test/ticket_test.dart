import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/state/troubles.dart';

void main() {
  test('of an app that no longer answers, only the functions of the thread that should have', () {
    const trace = '''
----- pid 1 at 2026-12-25 -----
Cmd line: com.wicramachine.slicer_mobile

"Signal Catcher" daemon prio=10
  at of.another.Thread.run(Thread.java:1)

"main" prio=5 tid=1 Native
  | state=S name=cadeau-secret.stl
  native: #00 pc 000000000008f0ec  /apex/com.android.runtime/lib64/bionic/libc.so (syscall+28) (BuildId: 5b7a)
  native: #01 pc 00000000000931cc  /data/app/~~a==/base.apk!libslicer_engine.so (offset 0x1c) (Slic3r::GUI::View::draw(std::function<void ()> const&)+140) (BuildId: 77)
  native: #02 pc 00000000000931cc  /data/app/~~a==/base.apk!libslicer_engine.so (offset 0x1c) (Slic3r::GUI::View::draw(std::function<void ()> const&)+180) (BuildId: 77)
  native: #03 pc 00000000000931cc  /data/cadeau-secret.stl (deleted)
  at android.os.MessageQueue.nativePollOnce(Native method)
  - waiting on <0x1> (a cadeau-secret)

"Thread-2" prio=5
  at not.this.One.run(One.java:1)
''';
    expect(Troubles.functions(trace), ['syscall', 'Slic3r::GUI::View::draw', 'android.os.MessageQueue.nativePollOnce']);
  });

  test('of a fall, the signal and the functions, never what the memory held', () {
    const trace =
        'google/sdk/14:user\nSIGSEGV\nSEGV_MAPERR\n/data/app/~~a==/base.apk\n*Slic3r::Print::process(long*, bool)\nsc_call\nMon cadeau (secret).stl\n192.168.1.20\n'
        'https://maison.example/api\nabort\n';
    expect(Troubles.functions(trace), ['SIGSEGV', 'Slic3r::Print::process', 'sc_call']);
  });

  test('the page stays short enough for GitHub, and keeps the beginning of the report', () {
    final page = Ticket(title: '', report: [for (var i = 0; i < 2000; i++) 'été numéro $i'].join('\n')).page('Je découpais\nune pièce');
    expect(page.toString().length, lessThanOrEqualTo(4000));
    expect(page.queryParameters['title'], 'Je découpais');
    expect(page.queryParameters['fait'], 'Je découpais\nune pièce');
    expect(page.queryParameters['rapport'], startsWith('été numéro 0\nété numéro 1\n'));
  });
}
