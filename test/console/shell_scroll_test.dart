import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/console/bottom_terminal.dart';
import 'package:xterm2/xterm.dart';

import '../support/fake_console_pty.dart';

void main() {
  late FakeConsoleWorld world;
  late BottomTerminal shell;
  late List<String> output;

  setUp(() {
    world = FakeConsoleWorld();
    shell = BottomTerminal(job: 'aaaaaaaa', runtime: world.runtime());
    output = [];
    shell.terminal.onOutput = output.add;
  });

  tearDown(() {
    shell.dispose();
    world.cleanUp();
  });

  Future<TerminalViewState> show(WidgetTester t) async {
    await t.pumpWidget(
      MaterialApp(
        home: SizedBox(
          height: 200,
          child: TerminalView(shell.terminal, controller: shell.controller),
        ),
      ),
    );
    return t.state<TerminalViewState>(find.byType(TerminalView));
  }

  Future<void> wheel(WidgetTester t, TerminalViewState view) async {
    await t.sendEventToBinding(
      PointerScrollEvent(
        position: view.renderTerminal.localToGlobal(const Offset(2, 2)),
        scrollDelta: Offset(0, -view.renderTerminal.lineHeight),
      ),
    );
    await t.pump();
  }

  testWidgets('a shell forwards the wheel to an alternate-screen app', (
    t,
  ) async {
    shell.terminal.write('\x1b[?1049h\x1b[?1000h\x1b[?1006h');
    final view = await show(t);
    await wheel(t, view);
    expect(output, contains('\x1b[<64;1;1M'));
  });

  /// The owner's word of 2026-10-29: «когда переключаюсь на сессию codex,
  /// скролл не работает, пока не ткну мышкой в консоль». A trackpad
  /// scrolls by pan-zoom, which says no wheel event: the report went to the
  /// top-left cell until a press told where the pointer was.
  testWidgets('a shell sends a trackpad swipe to the cell under the pointer', (
    t,
  ) async {
    shell.terminal.write('\x1b[?1049h\x1b[?1000h\x1b[?1006h');
    final view = await show(t);
    final cell = view.renderTerminal.cellSize;
    final at = view.renderTerminal.localToGlobal(
      Offset(cell.width * 10.5, cell.height * 4.5),
    );
    final pad = TestPointer(1, PointerDeviceKind.trackpad);
    await t.sendEventToBinding(pad.panZoomStart(at));
    for (var i = 1; i <= 4; i++) {
      await t.sendEventToBinding(
        pad.panZoomUpdate(at, pan: Offset(0, cell.height * i)),
      );
      await t.pump();
    }
    await t.sendEventToBinding(pad.panZoomEnd());
    await t.pump();
    expect(output, isNotEmpty);
    expect(output.toSet(), {'\x1b[<64;11;5M'});
  });

  /// Task 442: the wide tables of Claude Code scroll sideways by the mouse's
  /// reports 66 and 67, and a trackpad's gesture sent none.
  testWidgets('a shell sends a sideways swipe a column a cell', (t) async {
    shell.terminal.write('\x1b[?1049h\x1b[?1000h\x1b[?1006h');
    final view = await show(t);
    final cell = view.renderTerminal.cellSize;
    final at = view.renderTerminal.localToGlobal(
      Offset(cell.width * 10.5, cell.height * 4.5),
    );
    for (final (side, report) in [(-1, 67), (1, 66)]) {
      output.clear();
      final pad = TestPointer(1, PointerDeviceKind.trackpad);
      await t.sendEventToBinding(pad.panZoomStart(at));
      for (var i = 1; i <= 6; i++) {
        await t.sendEventToBinding(
          pad.panZoomUpdate(at, pan: Offset(cell.width * i * side, 0)),
        );
        await t.pump();
      }
      await t.sendEventToBinding(pad.panZoomEnd());
      await t.pumpAndSettle();
      expect(output, List.filled(6, '\x1b[<$report;11;5M'));
    }
  });

  testWidgets('a shell scrolls an alternate app without mouse reporting', (
    t,
  ) async {
    shell.terminal.write('\x1b[?1049h');
    final view = await show(t);
    await wheel(t, view);
    expect(output, contains('\x1b[A'));
  });

  testWidgets('a plain shell wheel scrolls history without typing keys', (
    t,
  ) async {
    final view = await show(t);
    shell.terminal.write(List.generate(200, (i) => 'line $i\r\n').join());
    await t.pump();
    final position = view.scrollableState!.position;
    final before = position.pixels;
    expect(before, greaterThan(0));
    await wheel(t, view);
    expect(position.pixels, lessThan(before));
    expect(output, isEmpty);
  });

  testWidgets('a shell keeps mouse selection when an app requests reporting', (
    t,
  ) async {
    shell.terminal.write('\x1b[?1049h\x1b[?1000h\x1b[?1006hHello world');
    final view = await show(t);
    final cell = view.renderTerminal.cellSize;
    final start = view.renderTerminal.localToGlobal(
      Offset(cell.width * 0.5, cell.height * 0.5),
    );
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await t.sendEventToBinding(pointer.down(start));
    await t.sendEventToBinding(pointer.move(start + Offset(cell.width * 5, 0)));
    await t.sendEventToBinding(pointer.up());
    await t.pump();
    expect(shell.controller.selection, isNotNull);
    expect(output, isEmpty);
  });
}
