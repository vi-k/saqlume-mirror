import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/bottom_memory.dart';
import 'package:saqlume/console/console_conductor.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_session.dart';

import 'fake_bottom_store.dart';
import 'fake_console_pty.dart';

/// Opens nothing: a case about the window is not about links.
final class NoLinkOpener implements LinkOpener {
  final asked = <Uri>[];

  @override
  Future<bool> open(Uri target) async {
    asked.add(target);
    return false;
  }

  /// The files asked to be selected in the Finder.
  final selected = <String>[];

  @override
  Future<bool> select(String path) async {
    selected.add(path);
    return false;
  }
}

/// The links of a case's consoles: no file is there, and no sound is made.
ConsoleLinks caseLinks(FakeConsoleWorld world) => ConsoleLinks(
  opener: NoLinkOpener(),
  home: '/Users/owner',
  hostNames: const {'owner-mac'},
  note: world.journal.add,
  exists: (_) => false,
  beep: () {},
);

typedef WindowConsoles = ({
  FakeConsoleWorld world,
  ConsoleConductor conductor,
  ConsoleLinks links,
  BottomMemory bottoms,
});

/// The window's consoles on a fake world: no pty and no `claude` behind
/// them, only what the case says.
WindowConsoles windowConsoles({FakeConsoleWorld? world}) {
  final fake = world ?? FakeConsoleWorld();
  final conductor = ConsoleConductor(runtime: fake.runtime());
  addTearDown(conductor.dispose);
  addTearDown(fake.cleanUp);
  return (
    world: fake,
    conductor: conductor,
    links: caseLinks(fake),
    bottoms: BottomMemory(store: FakeBottomStore()),
  );
}

/// The terminal the host named for [console], once it has: the console asks
/// it after its viewer starts, a few turns of the event loop later.
Future<String> ttyOf(ConsoleSession console) async {
  for (var turn = 0; turn < 20; turn++) {
    if (console.tty case final tty?) return tty;
    await pumpEventQueue();
  }
  fail('the console of ${console.job} was never given its terminal');
}

/// Until [done], on the real clock, up to ten seconds. What a console types
/// waits for its own timers, a quarter and half a second after the prompt,
/// and under load they fired after the 400 ms the cases slept, which then
/// failed at their expect.
Future<void> settleConsole(bool Function() done, String what) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > const Duration(seconds: 10)) {
      fail('$what did not come in 10 s');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// [ttyOf] under a widget tester's clock.
Future<String> ttyIn(WidgetTester tester, ConsoleSession console) async {
  for (var turn = 0; turn < 20; turn++) {
    if (console.tty case final tty?) return tty;
    await tester.pump(const Duration(milliseconds: 100));
  }
  fail('the console of ${console.job} was never given its terminal');
}
