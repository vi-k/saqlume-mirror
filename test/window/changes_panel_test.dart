import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/changes/changes_side.dart';
import 'package:saqlume/changes/task_changes.dart';
import 'package:saqlume/changes/task_changes_view.dart';
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/tracker/tracker_model.dart' show trackerChangesTabPath;
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/tab_rail.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/right_fold.dart';
import '../support/snapshot_fixtures.dart';
import '../support/task_changes_fakes.dart';
import '../support/todo_io.dart';
import '../support/window_app.dart';

/// The changes of a task or a session over the whole centre, and their list
/// a tab of the right panel (task 483).
void main() {
  late FakeHelper helper;
  late FakeNativeHost host;
  late FakeConsoleWorld world;
  const project = '/Users/owner/dev/app';
  const job = '975e0f1b';
  const row = 'job:$job';
  final path = trackerChangesTabPath(project, 13);
  final other = trackerChangesTabPath(project, 14);

  setUp(() {
    helper = FakeHelper()
      ..reply('describe_task_changes', summaryJson())
      ..reply('task_changes_files', {
        'files': [changedFile('lib/a.dart', old: 'a1', now: 'a2')],
      });
    host = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    world = FakeConsoleWorld()..leavesOnWrite = {'\x1a'};
  });

  Finder inside(String area, Type what) =>
      find.descendant(of: find.byKey(Key(area)), matching: find.byType(what));
  final list = inside('window-right', ChangesSide);
  final diff = inside('window-centre', TaskChangesView);
  final button = find.byKey(const Key('tab-changes'));

  PanelTab? openTab(WidgetTester tester) =>
      tester.widget<TabRail>(find.byType(TabRail)).open;

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
  }

  Future<WindowCase> open(
    WidgetTester tester, {
    WindowLayout? layout,
    Size size = const Size(1700, 900),
    TodoBook? todo,
  }) async {
    final opened = await openWindow(
      tester,
      helper,
      size: size,
      layout: (layout ?? WindowLayout.initial).showing(
        DashboardSection.overview,
        job: job,
      ),
      snapshot: snapshotJson(),
      world: world,
      todo: todo,
    );
    await settle(tester);
    return opened;
  }

  Future<void> changes(
    WidgetTester tester,
    WindowCase opened, [
    int task = 13,
  ]) async {
    opened.consoles.links.taskChanges!(project, task);
    await settle(tester);
  }

  Future<void> showTab(
    WidgetTester tester,
    WindowCase opened,
    String? path,
  ) async {
    opened.window.showFileTab(row, path);
    await settle(tester);
  }

  testWidgets('opened, they take the centre and list themselves in the panel; '
      'left, the panel is as it was, and their button is gone', (tester) async {
    final opened = await open(tester);
    expect(openTab(tester), PanelTab.health);
    expect(button, findsNothing);

    await changes(tester, opened);
    expect(openTab(tester), PanelTab.changes);
    expect(list, findsOneWidget);
    expect(diff, findsOneWidget);
    expect(button, findsOneWidget);
    expect(inside('window-centre', ChangesSide), findsNothing);
    expect(
      tester.getSize(diff).width,
      tester.getSize(find.byKey(const Key('window-centre'))).width,
    );

    await showTab(tester, opened, null);
    expect(openTab(tester), PanelTab.health);
    expect(button, findsNothing);
    expect(list, findsNothing);

    await showTab(tester, opened, path);
    expect(list, findsOneWidget);
    await opened.consoles.conductor.releaseAll();
  });

  testWidgets('a panel folded opens with them and is folded after them', (
    tester,
  ) async {
    final opened = await open(
      tester,
      layout: WindowLayout.initial.foldedRight(),
    );
    expect(openTab(tester), isNull);
    await changes(tester, opened);
    expect(list, findsOneWidget);
    await showTab(tester, opened, null);
    expect(openTab(tester), isNull);
    expect(find.byKey(const Key('window-right')), findsNothing);
    await opened.consoles.conductor.releaseAll();
  });

  testWidgets('another tab of the panel and a fold leave the diff and what is '
      'chosen, each tab of changes with a panel of its own', (tester) async {
    final opened = await open(tester);
    await changes(tester, opened);
    final book = tester.widget<TaskChangesView>(diff).book;
    book.choose(const ChangesStretches(2, 2));
    await settle(tester);

    await hostSays(tester, 'toggleTab', {'tab': 'todo'});
    expect(openTab(tester), PanelTab.todo);
    expect(diff, findsOneWidget);
    await hostSays(tester, 'toggleTab', {'tab': 'changes'});
    expect(list, findsOneWidget);
    expect(book.choice, const ChangesStretches(2, 2));

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(openTab(tester), isNull);
    expect(diff, findsOneWidget);
    expect(
      find.byKey(const ValueKey('changes-of-part')),
      findsOneWidget,
      reason: 'the head names the part the list named',
    );

    await changes(tester, opened, 14);
    expect(list, findsOneWidget);
    expect(tester.widget<ChangesSide>(list).book, isNot(same(book)));
    await showTab(tester, opened, path);
    expect(openTab(tester), isNull);
    await showTab(tester, opened, other);
    expect(openTab(tester), PanelTab.changes);

    // Asked for again, they are listed again.
    await changes(tester, opened);
    expect(list, findsOneWidget);
    expect(tester.widget<ChangesSide>(list).book, same(book));
    expect(book.choice, const ChangesStretches(2, 2));
    await opened.consoles.conductor.releaseAll();
  });

  testWidgets('⌃⌘C and the menu are theirs only while the centre shows '
      'changes', (tester) async {
    final opened = await open(tester);
    List<Object?> told() => [
      for (final call in host.calls)
        if (call.method == 'setChangesMenu')
          (call.arguments as Map)['available'],
    ];
    expect(told(), [false]);
    await hostSays(tester, 'toggleTab', {'tab': 'changes'});
    expect(openTab(tester), PanelTab.health);

    await changes(tester, opened);
    expect(told(), [false, true]);
    await hostSays(tester, 'toggleTab', {'tab': 'changes'});
    expect(openTab(tester), isNull);
    await showTab(tester, opened, null);
    expect(told(), [false, true, false]);
    await opened.consoles.conductor.releaseAll();
  });

  testWidgets('a restart stands on them as they were left', (tester) async {
    final opened = await open(
      tester,
      layout: WindowLayout.initial.withChangesOpened(row, path),
    );
    expect(diff, findsOneWidget);
    expect(list, findsOneWidget);
    await showTab(tester, opened, null);
    expect(openTab(tester), PanelTab.health);
    await opened.consoles.conductor.releaseAll();
  });

  group('the console under them is told no new size', () {
    for (final (name, layout) in [
      ('with the panel open', WindowLayout.initial),
      ('with the panel folded', WindowLayout.initial.foldedRight()),
    ]) {
      testWidgets(name, (tester) async {
        final opened = await open(tester, layout: layout);
        final pty = world.ptys.single;
        // The first tab of a console with no History brings the bar of tabs,
        // whatever the tab is.
        opened.window.openFileTab(row, '$project/a.txt');
        await settle(tester);
        await showTab(tester, opened, null);
        final sizes = [...pty.sizes];
        expect(sizes, isNotEmpty);

        await changes(tester, opened);
        expect(pty.sizes, sizes);
        final side = tester.getSize(list).width;
        await tester.dragFrom(
          tester.getTopLeft(find.byKey(const Key('window-right'))) +
              const Offset(-1, 300),
          const Offset(-120, 0),
          kind: PointerDeviceKind.mouse,
        );
        await settle(tester);
        expect(tester.getSize(list).width, greaterThan(side + 80));
        expect(pty.sizes, sizes);
        await hostSays(tester, 'toggleTab', {'tab': 'changes'});
        expect(pty.sizes, sizes);
        await showTab(tester, opened, null);
        expect(pty.sizes, sizes);
        await opened.consoles.conductor.releaseAll();
      });
    }
  });

  testWidgets('a task typed in the To Do tab is added as they open over it, '
      'and the console has the keys', (tester) async {
    final root = Directory.systemTemp.createTempSync('window_changes_todo');
    addTearDown(() => root.deleteSync(recursive: true));
    final folder = root.resolveSymbolicLinksSync();
    final file = File('$folder/todo.md')..writeAsStringSync('- [ ] a\n');
    final book = TodoBook(
      settle: const Duration(hours: 1),
      finder: findTodoAtOnce,
    );
    world.folders[job] = folder;
    final opened = await open(tester, todo: book);
    opened.window.setTodoFile(folder, file.path);
    final document = book.open(file.path);
    await settleTodoIo(tester, () => document.state is TodoReady);
    await tester.pump();
    await hostSays(tester, 'toggleTab', {'tab': 'todo'});
    final newTask = find.byKey(const Key('todo-new'));
    expect(
      tester.widget<TextField>(newTask).focusNode!.hasPrimaryFocus,
      isTrue,
    );
    await tester.enterText(newTask, 'b');

    await changes(tester, opened);
    expect(openTab(tester), PanelTab.changes);
    expect(document.text, '- [ ] a\n- b\n');
    await opened.consoles.conductor.releaseAll();
    await closeTodoBook(tester, book);
  });
}
