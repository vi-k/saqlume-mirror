import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/todo/todo_row_parts.dart';
import 'package:saqlume/todo/todo_rows.dart';
import 'package:saqlume/todo/todo_text.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/list_memory.dart';
import '../support/todo_io.dart';
import '../support/todo_note.dart';

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

Finder _item(int line) => find.byKey(Key('todo-item-$line'));
Finder _box(int line) => find.byKey(Key('todo-box-$line'));
Finder _remove(int line) => find.byKey(Key('todo-remove-$line'));
Finder _comment(int line) => find.byKey(Key('todo-comment-$line'));
Finder _send(int line) => find.byKey(Key('todo-send-$line'));
Finder _sentMark(int line) => find.byKey(Key('todo-sent-$line'));
Finder _grip(int line) => find.byKey(Key('todo-grip-$line'));
final _drop = find.byKey(const Key('todo-drop'));
final _edit = find.byKey(const Key('todo-edit'));
Finder _note(int line) => find.byKey(Key('todo-note-$line'));
final _noteEdit = find.byKey(const Key('todo-note-edit'));

/// Words that fill the first line of a row to its end, so its buttons do not
/// fit there and stand on a tab over it.
const _fullLine =
    'abcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghij';

void main() {
  late Directory root;
  late String file;
  late TodoBook book;
  late WindowController window;
  late FocusNode before;
  late FocusNode after;
  late FocusNode left;
  late FocusNode right;

  /// The keys the terminals around the rows were given.
  late List<LogicalKeyboardKey> heardBeside;

  setUp(() {
    root = Directory.systemTemp.createTempSync('todo_rows_test');
    file = '${root.resolveSymbolicLinksSync()}/TODO.md';
    book = TodoBook(settle: const Duration(hours: 1));
    window = WindowController(memory: ListMemory());
    before = FocusNode(debugLabel: 'before');
    after = FocusNode(debugLabel: 'after');
    left = FocusNode(debugLabel: 'left');
    right = FocusNode(debugLabel: 'right');
    heardBeside = [];
  });

  tearDown(() {
    before.dispose();
    after.dispose();
    left.dispose();
    right.dispose();
    window.dispose();
    root.deleteSync(recursive: true);
  });

  /// A case over the rows of a file holding [text], read; the book is
  /// closed at the end inside the case, its file work being real I/O.
  void rowsTest(
    String description,
    String text,
    Future<void> Function(WidgetTester tester, TodoDocument document) body, {
    TodoSend? onSend,
    TodoSessions? sessions,
  }) {
    testWidgets(description, (tester) async {
      File(file).writeAsStringSync(text);
      await closingTodoBook(tester, () => book, () async {
        // Opened on the real loop, so that it hears the file change between
        // frames.
        final document = (await tester.runAsync(() async => book.open(file)))!;
        await settleTodoIo(tester, () => document.state is TodoReady);
        // A terminal on every side: what takes the keys when they leave.
        Widget beside(FocusNode node, {double? width, double? height}) => Focus(
          focusNode: node,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent) heardBeside.add(event.logicalKey);
            return KeyEventResult.ignored;
          },
          child: SizedBox(width: width, height: height),
        );
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(
              child: Column(
                children: [
                  beside(before, height: 20),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      beside(left, width: 20, height: 20),
                      SizedBox(
                        width: 300,
                        child: TodoRows(
                          document: document,
                          window: window,
                          onSend: onSend,
                          sessions: sessions,
                        ),
                      ),
                      beside(right, width: 20, height: 20),
                    ],
                  ),
                  beside(after, height: 20),
                ],
              ),
            ),
          ),
        );
        await body(tester, document);
      });
    }, variant: _macOS);
  }

  /// Whether the keys are in the rows and not in the field of the words.
  bool keysInRows() {
    final focus = FocusManager.instance.primaryFocus;
    return focus != before &&
        focus != after &&
        focus != left &&
        focus != right &&
        focus?.context?.findAncestorWidgetOfExactType<TodoRows>() != null;
  }

  bool fieldFocused(WidgetTester tester) =>
      tester.widget<TextField>(_edit).focusNode!.hasFocus;

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
  }

  /// Tab, then Shift-Tab.
  Future<void> tabs(WidgetTester tester) async {
    await press(tester, LogicalKeyboardKey.tab);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
  }

  /// The words of the task at [line] in their field, with the keys.
  Future<void> editAt(WidgetTester tester, int line) async {
    await tester.tap(_item(line));
    await tester.pump();
    await tester.pump();
  }

  /// The file's text once what is pending is written.
  Future<String> written(WidgetTester tester, TodoDocument document) async {
    await runTodoIo(tester, document.flush);
    return File(file).readAsStringSync();
  }

  bool noteFocused(WidgetTester tester) =>
      tester.widget<TextField>(_noteEdit).focusNode!.hasFocus;

  TextEditingController noteTyped(WidgetTester tester) =>
      tester.widget<TextField>(_noteEdit).controller!;

  /// The comment of the task at [line] in its field, with the keys, the
  /// caret at its end: the press lands right of its last line.
  Future<void> noteAt(WidgetTester tester, int line) async {
    await tester.tapAt(tester.getBottomRight(_note(line)) - const Offset(1, 1));
    await tester.pump();
    await tester.pump();
  }

  /// Enter; returns whether a widget took it.
  Future<bool> enter(WidgetTester tester) async {
    final taken = await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    return taken;
  }

  /// Down; returns whether a widget took it.
  Future<bool> down(WidgetTester tester) async {
    final taken = await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.pump();
    return taken;
  }

  /// Up; returns whether a widget took it.
  Future<bool> up(WidgetTester tester) async {
    final taken = await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.pump();
    return taken;
  }

  /// Backspace; returns whether a widget took it.
  Future<bool> backspace(WidgetTester tester) async {
    final taken = await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    await tester.pump();
    return taken;
  }

  TextEditingController wordsTyped(WidgetTester tester) =>
      tester.widget<TextField>(_edit).controller!;

  /// Shift-Enter; returns whether a widget took it.
  Future<bool> shiftEnter(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    final taken = await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    await tester.pump();
    return taken;
  }

  rowsTest(
    'a press on the words opens a field with them and the keys',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      expect(_edit, findsNothing);

      await editAt(tester, 1);

      expect(_edit, findsOneWidget);
      final field = tester.widget<TextField>(_edit);
      expect(field.controller!.text, 'b');
      expect(field.maxLines, isNull, reason: 'as many lines as the words');
      expect(fieldFocused(tester), isTrue);
      expect(find.text('a'), findsOneWidget, reason: 'the other row stays');
    },
  );

  rowsTest('Enter puts the new words in the file', '- [ ] a\n- [ ] b\n', (
    tester,
    document,
  ) async {
    await editAt(tester, 1);
    await tester.enterText(_edit, 'bee  ');
    await press(tester, LogicalKeyboardKey.enter);

    expect(document.text, '- [ ] a\n- [ ] bee\n');
    expect(_edit, findsNothing);
    expect(find.text('bee'), findsOneWidget);
    expect(await written(tester, document), '- [ ] a\n- [ ] bee\n');
  });

  rowsTest('the keys going elsewhere put the words in the file', '- [ ] a\n', (
    tester,
    document,
  ) async {
    await editAt(tester, 0);
    await tester.enterText(_edit, 'aye');

    after.requestFocus();
    await tester.pump();

    expect(document.text, '- [ ] aye\n');
    expect(_edit, findsNothing);
    expect(after.hasFocus, isTrue, reason: 'the keys went where they were');
  });

  /// `docs/backlog.md`, To Do: Escape while an input method composes was
  /// not tried. It is the input method's, as Enter is.
  rowsTest(
    'Escape while an input method composes is its own, and the field stays',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 1);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'bか',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 1, end: 2),
        ),
      );
      await tester.pump();
      await press(tester, LogicalKeyboardKey.escape);
      expect(_edit, findsOneWidget);

      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'b',
          selection: TextSelection.collapsed(offset: 1),
        ),
      );
      await tester.pump();
      await press(tester, LogicalKeyboardKey.escape);
      expect(_edit, findsNothing);
      expect(document.text, '- [ ] a\n- [ ] b\n');
    },
  );

  /// `docs/backlog.md`, To Do: two tasks of the same words may change
  /// places when one is edited. A task come above the one edited moves it,
  /// and its field closes, writing nothing, though its twin came to its
  /// line: the words typed went to the twin.
  rowsTest(
    'the field of the second of two tasks of the same words writes it, and '
        'closes once a task comes above',
    '- [ ] a\n- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 1);
      await tester.enterText(_edit, 'a2');
      expect(await enter(tester), isTrue);
      expect(document.text, '- [ ] a\n- [ ] a2\n- [ ] b\n');

      document.edit('- [ ] a\n- [ ] a\n- [ ] b\n');
      await tester.pump();
      await editAt(tester, 1);
      await tester.enterText(_edit, 'a2');
      document.edit('- [ ] new\n${document.text}');
      await tester.pump();
      expect(_edit, findsNothing);
      await press(tester, LogicalKeyboardKey.enter);
      expect(document.text, '- [ ] new\n- [ ] a\n- [ ] a\n- [ ] b\n');
    },
  );

  rowsTest(
    'the comment field of the second of two same tasks closes once a task '
        'comes above',
    '- [ ] a\n\n  why\n- [ ] a\n\n  why\n',
    (tester, document) async {
      await noteAt(tester, 3);
      await tester.enterText(_noteEdit, 'mine');
      document.edit('- [ ] new\n\n  x\n${document.text}');
      await tester.pump();
      expect(_noteEdit, findsNothing);
      await enter(tester);
      expect(
        document.text,
        '- [ ] new\n\n  x\n- [ ] a\n\n  why\n- [ ] a\n\n  why\n',
      );
    },
  );

  rowsTest('Escape leaves the file as it was', '- [ ] a\n- [ ] b\n', (
    tester,
    document,
  ) async {
    await editAt(tester, 1);
    await tester.enterText(_edit, 'bee');
    await press(tester, LogicalKeyboardKey.escape);

    expect(_edit, findsNothing);
    expect(document.text, '- [ ] a\n- [ ] b\n');
    expect(find.text('b'), findsOneWidget);
    expect(await written(tester, document), '- [ ] a\n- [ ] b\n');
  });

  rowsTest(
    'no words and Enter take the task away',
    '- [ ] a\n- [ ] b\n  more\n- [ ] c\n',
    (tester, document) async {
      await editAt(tester, 1);
      await tester.enterText(_edit, '  ');
      await press(tester, LogicalKeyboardKey.enter);

      expect(document.text, '- [ ] a\n- [ ] c\n');
      expect(await written(tester, document), '- [ ] a\n- [ ] c\n');
    },
  );

  rowsTest(
    'no words and the keys going take the task away, as Enter does',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 0);
      await tester.enterText(_edit, '');
      after.requestFocus();
      await tester.pump();

      expect(document.text, '- [ ] b\n');
      expect(_edit, findsNothing);
      // The keys leaving the rows write the file on the fake loop already
      // ([written] would wait on that write from the real one).
      String onDisk() => File(file).readAsStringSync();
      await settleTodoIo(tester, () => onDisk() == '- [ ] b\n');
      expect(onDisk(), '- [ ] b\n');
    },
  );

  rowsTest(
    'no words and a press on the next task take the task away and open the next',
    '- [ ] a\n- [ ] b\n- [ ] c\n',
    (tester, document) async {
      await editAt(tester, 1);
      await tester.enterText(_edit, '');
      await tester.tap(find.text('c'));
      await tester.pump();
      await tester.pump();

      expect(document.text, '- [ ] a\n- [ ] c\n');
      expect(tester.widget<TextField>(_edit).controller!.text, 'c');
    },
  );

  rowsTest('no words and Escape leave the task', '- [ ] a\n', (
    tester,
    document,
  ) async {
    await editAt(tester, 0);
    await tester.enterText(_edit, '');
    await press(tester, LogicalKeyboardKey.escape);

    expect(document.text, '- [ ] a\n');
    expect(find.text('a'), findsOneWidget);
  });

  rowsTest(
    'the × of the row under the pointer takes the task away',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      expect(_remove(1), findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_item(1)));
      await tester.pump();
      expect(_remove(0), findsNothing);
      expect(_remove(1), findsOneWidget);

      await tester.tap(_remove(1));
      await tester.pump();

      expect(document.text, '- [ ] a\n');
      expect(await written(tester, document), '- [ ] a\n');
    },
  );

  rowsTest(
    'the row that comes under a pointer held still after a × shows its ×',
    '- [ ] a\n- [ ] b\n- [ ] c\n',
    (tester, document) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_item(1)));
      await tester.pump();
      await tester.tap(_remove(1));
      await tester.pump();
      expect(document.text, '- [ ] a\n- [ ] c\n');

      // Past the time a second click of the × is taken for a double one.
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
      await tester.pump();
      expect(find.text('c'), findsOneWidget);
      expect(_remove(1), findsOneWidget, reason: 'c is under the pointer');
      await written(tester, document);
    },
  );

  rowsTest(
    'a button of the rows stands on a ground of its own under the pointer',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      // The ground nearest the sign: the button's own, under the tab's.
      Color? ground(Finder sign) => tester
          .widgetList<DecoratedBox>(
            find.ancestor(of: sign, matching: find.byType(DecoratedBox)),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .firstOrNull
          ?.color;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_item(1)));
      await tester.pump();
      expect(ground(_remove(1)), isNull, reason: 'the pointer on the words');
      expect(ground(_send(1)), isNull);

      await mouse.moveTo(tester.getCenter(_remove(1)));
      await tester.pump();
      expect(ground(_remove(1)), isNotNull, reason: 'the pointer on the ×');
      expect(ground(_send(1)), isNull, reason: 'the one under the pointer');

      await mouse.moveTo(tester.getCenter(_send(1)));
      await tester.pump();
      expect(ground(_send(1)), isNotNull);
      expect(ground(_remove(1)), isNull);

      final undo = find.byKey(const Key('todo-undo'));
      await tester.tap(_box(0));
      await tester.pump();
      await mouse.moveTo(tester.getCenter(undo));
      await tester.pump();
      expect(
        ground(find.descendant(of: undo, matching: find.byType(Center))),
        isNotNull,
        reason: 'undo too',
      );
    },
    onSend: (_, {required send, onDropped}) => true,
  );

  rowsTest(
    'the comment sign of the row under the pointer opens its comment',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      expect(_comment(1), findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_item(1)));
      await tester.pump();
      expect(_comment(0), findsNothing);
      expect(_comment(1), findsOneWidget);
      expect(
        tester.getCenter(_comment(1)).dx,
        lessThan(tester.getCenter(_remove(1)).dx),
        reason: 'beside the ×, before it',
      );

      await tester.tap(_comment(1));
      await tester.pump();
      await tester.pump();

      expect(_noteEdit, findsOneWidget);
      expect(noteFocused(tester), isTrue);
      expect(noteTyped(tester).text, '');
      expect(find.text('Comment'), findsOneWidget, reason: 'the hint');
      expect(_comment(1), findsNothing, reason: 'the field is open');

      await tester.enterText(_noteEdit, 'why');
      expect(await enter(tester), isTrue);
      expect(document.text, '- [ ] a\n- [ ] b\n\n  why\n');
      expect(await written(tester, document), '- [ ] a\n- [ ] b\n\n  why\n');
    },
  );

  /// The owner's word of 2026-10-30, «нужна кнопка переноса задачи в консоль
  /// сессии».
  final sent = <String>[];
  final sends = <bool>[];
  rowsTest(
    'the triangle of the row under the pointer sends its task after its '
        'file, its comment below, and leaves it; with Command only puts it '
        'in, a new line after it',
    '- [ ] a\n- [ ] b\n  more\n\n  why\n\n  how\n',
    (tester, document) async {
      sent.clear();
      sends.clear();
      expect(_send(1), findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_item(1)));
      await tester.pump();
      expect(_send(0), findsNothing);
      expect(_send(1), findsOneWidget);
      expect(
        tester.getCenter(_send(1)).dx,
        lessThan(tester.getCenter(_remove(1)).dx),
        reason: 'away from the ×',
      );

      await tester.tap(_send(1));
      await tester.pump();

      expect(sent, ['A task from TODO.md: b more\n\nwhy\n\nhow']);
      expect(sends, [true]);
      expect(document.text, '- [ ] a\n- [ ] b\n  more\n\n  why\n\n  how\n');
      expect(_edit, findsNothing, reason: 'no field opened');

      // «в ToDo при нажатии на треугольник при нажатой Cmd отправлять без
      // Enter», «но с переводом строки, чтобы потом вставить следующую
      // задачу» (the owner, 2026-11-15).
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(_send(1));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(sent.last, 'A task from TODO.md: b more\n\nwhy\n\nhow\n');
      expect(sends, [true, false]);
    },
    onSend: (task, {required send, onDropped}) {
      sent.add(task);
      sends.add(send);
      return true;
    },
  );

  /// The owner's word of 2026-11-03, «придумай способ помечать задачу ToDo
  /// после отправки агенту», and the plan he took: the sign of the session's
  /// row, its name and the time under the pointer, a press that brings it up.
  final opened = <String>[];
  final shownSession = <({String id, String name})?>[];
  final sessions = TodoSessions(
    shown: () => shownSession.lastOrNull,
    markOf: (context, id) => id == 's1'
        ? const SizedBox.square(key: Key('mark-s1'), dimension: 14)
        : null,
    open: opened.add,
  );
  final sentAt = DateTime(2026, 11, 3, 13, 40);
  String tooltipOf(WidgetTester tester, Finder mark) => tester
      .widget<Tooltip>(
        find.descendant(of: mark, matching: find.byType(Tooltip)),
      )
      .message!;
  Future<TestGesture> hover(WidgetTester tester, Finder at) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(at));
    await tester.pump();
    return mouse;
  }

  rowsTest(
    'a task sent wears the sign of its session, its name and time under the '
        'pointer, and a press on it, the tab standing, brings it up',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      opened.clear();
      shownSession
        ..clear()
        ..add((id: 's1', name: 'fix bugs'));
      expect(_sentMark(1), findsNothing);
      await hover(tester, _item(1));
      await withClock(Clock.fixed(sentAt), () async {
        await tester.tap(_send(1));
        await tester.pump();
        expect(_sentMark(0), findsNothing);
        expect(_sentMark(1), findsOneWidget);
        expect(
          find.descendant(
            of: _sentMark(1),
            matching: find.byKey(const Key('mark-s1')),
          ),
          findsOneWidget,
        );
        expect(tooltipOf(tester, _sentMark(1)), 'Sent to “fix bugs”, 13:40');
      });
      expect(window.layout.todoSent, {
        file: TodoMarks(
          text: '- [ ] a\n- [ ] b\n',
          marks: [
            TodoSent(
              words: 'b',
              line: 1,
              session: 's1',
              name: 'fix bugs',
              at: sentAt,
            ),
          ],
        ),
      });
      expect(_send(1), findsOneWidget, reason: 'the tab still stands');
      expect(
        tester.getRect(_sentMark(1)).left,
        greaterThanOrEqualTo(tester.getRect(_remove(1)).right),
        reason: 'the tab leaves the sign uncovered',
      );
      await tester.tap(_sentMark(1));
      await tester.pump();
      expect(opened, ['s1']);
      expect(document.text, '- [ ] a\n- [ ] b\n', reason: 'the file as it was');
    },
    onSend: (_, {required send, onDropped}) => true,
    sessions: sessions,
  );

  /// «в ToDo выделяй кнопки при наведении» (the owner, 2026-11-02): the sign
  /// of a task sent that a press brings up is lit under the pointer as the
  /// buttons of the tab are ([HoverGround]); task 309.
  rowsTest(
    'the sign of a task sent stands on a ground of its own under the pointer',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      shownSession
        ..clear()
        ..add((id: 's1', name: 'fix bugs'));
      Color? ground() => tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: _sentMark(1),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .firstOrNull
          ?.color;
      final mouse = await hover(tester, _item(1));
      await tester.tap(_send(1));
      await tester.pump();
      expect(_sentMark(1), findsOneWidget);
      expect(ground(), isNull, reason: 'the pointer on the triangle');

      await mouse.moveTo(tester.getCenter(_sentMark(1)));
      await tester.pump();
      expect(
        ground(),
        HoverGround.colour(Theme.of(tester.element(_sentMark(1)))),
        reason: 'the pointer on the sign',
      );

      await mouse.moveTo(tester.getCenter(_item(0)));
      await tester.pump();
      expect(ground(), isNull, reason: 'the pointer gone');
    },
    onSend: (_, {required send, onDropped}) => true,
    sessions: sessions,
  );

  /// «выдели задачи, взятые в работу, цветом» (2026-11-06): the words of a
  /// task sent stand in the theme's colour.
  rowsTest(
    'a task sent stands in colour among the others',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      shownSession
        ..clear()
        ..add((id: 's1', name: 'fix bugs'));
      Color? colourOf(int line, String words) => tester
          .widget<Text>(
            find.descendant(of: _item(line), matching: find.text(words)),
          )
          .style
          ?.color;
      final primary = markMoving(Theme.of(tester.element(_item(0))).brightness);
      expect(colourOf(1, 'b'), isNot(primary));
      await hover(tester, _item(1));
      await tester.tap(_send(1));
      await tester.pump();
      expect(colourOf(1, 'b'), primary);
      expect(colourOf(0, 'a'), isNot(primary));
    },
    onSend: (_, {required send, onDropped}) => true,
    sessions: sessions,
  );

  /// `docs/backlog.md`, To Do: codex with no composer on the screen does
  /// not take the task, and the row wore the sign of a send all the same.
  rowsTest(
    'a task the session did not take wears no sign, and the press beeps',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      shownSession
        ..clear()
        ..add((id: 's1', name: 'fix bugs'));
      final sounds = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemSound.play') sounds.add(call.arguments);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await hover(tester, _item(1));
      await tester.tap(_send(1));
      await tester.pump();
      expect(_sentMark(1), findsNothing);
      expect(window.layout.todoSent, isEmpty);
      expect(sounds, ['SystemSoundType.alert']);
    },
    onSend: (_, {required send, onDropped}) => false,
    sessions: sessions,
  );

  /// Tasks 178 and 180, the third review: a task the console took, then
  /// dropped — the owner went to the list or answered a dialog before it was
  /// typed — wore the sign of a send it never made.
  final dropSends = <void Function()?>[];
  rowsTest(
    'a task taken and then dropped loses its sign, others keep theirs',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      dropSends.clear();
      shownSession
        ..clear()
        ..add((id: 's1', name: 'fix bugs'));
      final mouse = await hover(tester, _item(0));
      await tester.tap(_send(0));
      await tester.pump();
      await mouse.moveTo(tester.getCenter(_item(1)));
      await tester.pump();
      await withClock(Clock.fixed(sentAt), () async {
        await tester.tap(_send(1));
        await tester.pump();
      });
      expect(_sentMark(0), findsOneWidget);
      expect(_sentMark(1), findsOneWidget);

      dropSends[1]!();
      await tester.pump();
      expect(_sentMark(1), findsNothing);
      expect(_sentMark(0), findsOneWidget, reason: 'it went');
      expect(window.layout.todoSent[file]?.marks.map((m) => m.words), ['a']);
    },
    onSend: (_, {required send, onDropped}) {
      dropSends.add(onDropped);
      return true;
    },
    sessions: sessions,
  );

  rowsTest(
    'a task dropped as it is taken wears no sign',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      shownSession
        ..clear()
        ..add((id: 's1', name: 'fix bugs'));
      await hover(tester, _item(1));
      await tester.tap(_send(1));
      await tester.pump();
      expect(_sentMark(1), findsNothing);
      expect(window.layout.todoSent, isEmpty);
    },
    onSend: (_, {required send, onDropped}) {
      onDropped?.call();
      return true;
    },
    sessions: sessions,
  );

  rowsTest(
    'a task sent with no row for the session shown wears the sign of a send, '
        'and one whose session is gone the robot that ended, pressing nothing',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      opened.clear();
      shownSession
        ..clear()
        ..add(null);
      await hover(tester, _item(0));
      await withClock(Clock.fixed(sentAt), () async {
        await tester.tap(_send(0));
        await tester.pump();
        window.setTodoSent(
          file,
          TodoMarks(
            text: document.text,
            marks: [
              ...window.layout.todoSent[file]!.marks,
              TodoSent(
                words: 'b',
                line: 1,
                session: 'gone',
                name: 'old',
                at: sentAt,
              ),
            ],
          ),
        );
        await tester.pump();
        expect(tooltipOf(tester, _sentMark(0)), 'Sent to the session, 13:40');
        expect(
          tooltipOf(tester, _sentMark(1)),
          'Sent to “old”, 13:40. The session is gone',
        );
      });
      AgentSign signOf(int line) => tester
          .widget<AgentMark>(
            find.descendant(
              of: _sentMark(line),
              matching: find.byType(AgentMark),
            ),
          )
          .sign;
      expect(signOf(0), AgentSign.play);
      expect(signOf(1), AgentSign.ended);
      await tester.tap(_sentMark(1));
      await tester.tap(_sentMark(0));
      await tester.pump();
      expect(opened, isEmpty);
    },
    onSend: (_, {required send, onDropped}) => true,
    sessions: sessions,
  );

  rowsTest(
    'the mark of a task sent follows the words it is given and the lines '
        'that move it, and a ticked task wears none',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      final mark = TodoSent(
        words: 'b',
        line: 1,
        session: 's1',
        name: 'fix bugs',
        at: sentAt,
      );
      window.setTodoSent(file, TodoMarks(text: document.text, marks: [mark]));
      await tester.pump();
      expect(_sentMark(1), findsOneWidget);

      await tester.tap(_item(1));
      await tester.pump();
      await tester.enterText(_edit, 'b2');
      expect(await enter(tester), isTrue);
      expect(document.text, '- [ ] a\n- [ ] b2\n');
      expect(window.layout.todoSent[file]!.marks, [
        mark.placed(words: 'b2', line: 1),
      ]);

      document.edit('- [ ] new\n- [ ] a\n- [ ] b3\n');
      await tester.pump();
      expect(window.layout.todoSent[file]!.marks, [
        mark.placed(words: 'b3', line: 2),
      ]);
      expect(_sentMark(2), findsOneWidget);
      expect(_sentMark(1), findsNothing);

      await tester.tap(_box(2));
      await tester.pump();
      expect(document.text, '- [ ] new\n- [ ] a\n- [x] b3\n');
      expect(_sentMark(2), findsNothing);
      expect(window.layout.todoSent[file]!.marks, [
        mark.placed(words: 'b3', line: 2),
      ], reason: 'kept, for the task opened again');
    },
    onSend: (_, {required send, onDropped}) => true,
    sessions: sessions,
  );

  rowsTest(
    'a send drops the marks of tasks no longer in the file',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      shownSession
        ..clear()
        ..add((id: 's1', name: 'fix bugs'));
      final old = TodoSent(words: 'a', line: 0, at: sentAt);
      window.setTodoSent(
        file,
        TodoMarks(
          text: document.text,
          marks: [
            old,
            TodoSent(words: 'gone', at: sentAt),
          ],
        ),
      );
      await tester.pump();
      await hover(tester, _item(1));
      await withClock(Clock.fixed(sentAt), () async {
        await tester.tap(_send(1));
        await tester.pump();
      });
      expect(window.layout.todoSent[file]!.marks, [
        old,
        TodoSent(
          words: 'b',
          line: 1,
          session: 's1',
          name: 'fix bugs',
          at: sentAt,
        ),
      ]);
    },
    onSend: (_, {required send, onDropped}) => true,
    sessions: sessions,
  );

  /// `docs/backlog.md`, To Do: two tasks of the same words shared one mark.
  rowsTest(
    'two tasks of the same words keep a mark each, through the lines that '
        'move them',
    '- [ ] a\n- [ ] a\n- [ ] b\n',
    (tester, document) async {
      shownSession
        ..clear()
        ..add((id: 's1', name: 'fix bugs'));
      final mouse = await hover(tester, _item(1));
      await withClock(Clock.fixed(sentAt), () async {
        await tester.tap(_send(1));
        await tester.pump();
        expect(_sentMark(1), findsOneWidget);
        expect(_sentMark(0), findsNothing, reason: 'the other a was not sent');

        shownSession.add(null);
        await mouse.moveTo(tester.getCenter(_item(0)));
        await tester.pump();
        await tester.tap(_send(0));
        await tester.pump();
        expect(tooltipOf(tester, _sentMark(0)), 'Sent to the session, 13:40');
        expect(tooltipOf(tester, _sentMark(1)), 'Sent to “fix bugs”, 13:40');

        document.edit('- [ ] new\n- [ ] a\n- [ ] a\n- [ ] b\n');
        await tester.pump();
        expect(_sentMark(0), findsNothing);
        expect(tooltipOf(tester, _sentMark(1)), 'Sent to the session, 13:40');
        expect(tooltipOf(tester, _sentMark(2)), 'Sent to “fix bugs”, 13:40');
        expect(_sentMark(3), findsNothing);
      });
    },
    onSend: (_, {required send, onDropped}) => true,
    sessions: sessions,
  );

  /// `docs/backlog.md`, To Do: words changed outside while no view of the
  /// file was open lost their mark.
  rowsTest(
    'a mark follows its task through a change made while no view of the '
        'file was open',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      window.setTodoSent(
        file,
        TodoMarks(
          text: document.text,
          marks: [
            TodoSent(
              words: 'b',
              line: 1,
              session: 's1',
              name: 'fix bugs',
              at: sentAt,
            ),
          ],
        ),
      );
      await tester.pump();
      expect(_sentMark(1), findsOneWidget);

      final app = tester.widget(find.byType(MaterialApp));
      await tester.pumpWidget(const SizedBox());
      document.edit('- [ ] new\n- [ ] a\n- [ ] b, rewritten\n');
      await withClock(Clock.fixed(sentAt), () async {
        await tester.pumpWidget(app);
        await tester.pump();
        expect(_sentMark(1), findsNothing);
        expect(tooltipOf(tester, _sentMark(2)), 'Sent to “fix bugs”, 13:40');
      });
    },
    onSend: (_, {required send, onDropped}) => true,
    sessions: sessions,
  );

  /// The owner, 2026-11-06: «я удалил задачу выделения цветов - цвет и
  /// значок агента перешёл на ряд ниже. после отмены не вернулся». The task
  /// went in one change with the next one's words rewritten.
  rowsTest(
    'a mark stays off the task after its own, gone in one change with it, '
        'and is back with its task',
    '- [ ] a\n- [ ] b\n- [ ] c, рабоют\n',
    (tester, document) async {
      window.setTodoSent(
        file,
        TodoMarks(
          text: document.text,
          marks: [
            TodoSent(
              words: 'b',
              line: 1,
              session: 's1',
              name: 'fix bugs',
              at: sentAt,
            ),
          ],
        ),
      );
      await tester.pump();
      expect(_sentMark(1), findsOneWidget);

      document.edit('- [ ] a\n- [ ] c, работают\n');
      await tester.pump();
      expect(_sentMark(1), findsNothing);

      document.edit('- [ ] a\n- [ ] b\n- [ ] c, работают\n');
      await tester.pump();
      expect(_sentMark(1), findsOneWidget);
      expect(_sentMark(2), findsNothing);
    },
    onSend: (_, {required send, onDropped}) => true,
    sessions: sessions,
  );

  /// The owner, 2026-11-09: «я удалил задачу, выделенную зеленым … и
  /// зеленый цвет перешёл на следующую задачу. я отменил - цвет не
  /// вернулся». A task written below the marked one after its send left the
  /// marks where they were, and the text they were placed in with them: the
  /// deletion was read against that text, a run replaced at the mark's line
  /// by the task written since.
  rowsTest(
    'a mark stays off a task written after its send, once its own is '
        'deleted, and is back with its task',
    '- [ ] fix the panel colours\n',
    (tester, document) async {
      window.setTodoSent(
        file,
        TodoMarks(
          text: document.text,
          marks: [
            TodoSent(
              words: 'fix the panel colours',
              line: 0,
              session: 's1',
              name: 'fix bugs',
              at: sentAt,
            ),
          ],
        ),
      );
      await tester.pump();
      expect(_sentMark(0), findsOneWidget);

      document.edit(
        '- [ ] fix the panel colours\n- [ ] fix the panel borders\n',
      );
      await tester.pump();
      expect(_sentMark(0), findsOneWidget);
      expect(_sentMark(1), findsNothing);

      document.edit('- [ ] fix the panel borders\n');
      await tester.pump();
      expect(_sentMark(0), findsNothing);

      document.edit(
        '- [ ] fix the panel colours\n- [ ] fix the panel borders\n',
      );
      await tester.pump();
      expect(_sentMark(0), findsOneWidget);
      expect(_sentMark(1), findsNothing);
    },
    onSend: (_, {required send, onDropped}) => true,
    sessions: sessions,
  );

  rowsTest(
    'a mark kept by its words alone, by a build before, is at the first task '
        'of its words',
    '- [ ] a\n- [ ] b\n- [ ] b\n',
    (tester, document) async {
      window.setTodoSent(
        file,
        TodoMarks(
          marks: [TodoSent(words: 'b', at: sentAt)],
        ),
      );
      await tester.pump();
      expect(_sentMark(0), findsNothing);
      expect(_sentMark(1), findsOneWidget);
      expect(_sentMark(2), findsNothing);
    },
    onSend: (_, {required send, onDropped}) => true,
    sessions: sessions,
  );

  rowsTest('rows with nowhere to send have no triangle', '- [ ] a\n', (
    tester,
    document,
  ) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(_item(0)));
    await tester.pump();
    expect(_remove(0), findsOneWidget);
    expect(_send(0), findsNothing);
  });

  /// The owner's word of 2026-10-30, «показывай кнопку комментария только,
  /// когда комментария ещё нет».
  rowsTest(
    'a task with a comment has no comment sign, and one without has it',
    '- [ ] a\n\n  old\n- [ ] b\n',
    (tester, document) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_item(0)));
      await tester.pump();
      expect(_remove(0), findsOneWidget);
      expect(_comment(0), findsNothing);

      await mouse.moveTo(tester.getCenter(_item(3)));
      await tester.pump();
      expect(_comment(3), findsOneWidget);
    },
  );

  rowsTest(
    'a comment the app does not edit has no comment sign',
    '- [ ] a\n\n  > quoted\n',
    (tester, document) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_item(0)));
      await tester.pump();

      expect(_remove(0), findsOneWidget);
      expect(_comment(0), findsNothing);
    },
  );

  rowsTest(
    'Tab, Shift-Tab, Enter and Escape keep the keys in the rows',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 0);

      await press(tester, LogicalKeyboardKey.tab);
      expect(fieldFocused(tester), isTrue, reason: 'Tab');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(fieldFocused(tester), isTrue, reason: 'Shift-Tab');
      expect(tester.widget<TextField>(_edit).controller!.text, 'a');

      await press(tester, LogicalKeyboardKey.enter);
      expect(_edit, findsNothing);
      expect(keysInRows(), isTrue, reason: 'Enter');
      await tabs(tester);
      expect(keysInRows(), isTrue, reason: 'Tab and Shift-Tab after Enter');

      await editAt(tester, 1);
      await press(tester, LogicalKeyboardKey.escape);
      expect(_edit, findsNothing);
      expect(keysInRows(), isTrue, reason: 'Escape');
      await tabs(tester);
      expect(keysInRows(), isTrue, reason: 'Tab and Shift-Tab after Escape');

      // Nor does Tab in «New task».
      final field = find.byKey(const Key('todo-new'));
      await tester.tap(field);
      await tester.pump();
      await press(tester, LogicalKeyboardKey.tab);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      expect(document.text, '- [ ] a\n- [ ] b\n');
    },
  );

  rowsTest(
    'the arrows keep the keys in the rows, and the caret in a field',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      const arrows = [
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight,
      ];
      Future<void> arrowsAndAKey(String after) async {
        for (final arrow in arrows) {
          await press(tester, arrow);
          expect(
            keysInRows(),
            isTrue,
            reason: '${arrow.debugName} after $after',
          );
        }
        await press(tester, LogicalKeyboardKey.keyX);
        expect(keysInRows(), isTrue, reason: 'a letter after $after');
        expect(heardBeside, isEmpty, reason: after);
      }

      await editAt(tester, 0);
      await press(tester, LogicalKeyboardKey.enter);
      expect(_edit, findsNothing);
      await arrowsAndAKey('Enter');

      await editAt(tester, 1);
      await press(tester, LogicalKeyboardKey.escape);
      expect(_edit, findsNothing);
      await arrowsAndAKey('Escape');
      expect(document.text, '- [ ] a\n- [ ] b\n');

      // In the words' field they move the caret, and the field keeps them.
      await editAt(tester, 0);
      final words = tester.widget<TextField>(_edit).controller!;
      words.selection = const TextSelection.collapsed(offset: 1);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(fieldFocused(tester), isTrue);
      expect(words.selection, const TextSelection.collapsed(offset: 0));
      await press(tester, LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(noteFocused(tester), isTrue, reason: 'Down: the comment');
      expect(heardBeside, isEmpty);
    },
  );

  rowsTest(
    'the arrows keep the keys on a button of the rows too',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      // A press on a box: undo has something to take back, and is a button.
      await tester.tap(_box(0));
      await tester.pump();
      // Its InkWell's own node, under the key.
      final node = FocusManager.instance.rootScope.descendants.firstWhere(
        (node) =>
            node.canRequestFocus &&
            node.context?.findAncestorWidgetOfExactType<InkWell>()?.key ==
                const ValueKey('todo-undo'),
      );
      node.requestFocus();
      await tester.pump();
      expect(node.hasPrimaryFocus, isTrue);

      for (final arrow in [
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight,
      ]) {
        node.requestFocus();
        await tester.pump();
        await press(tester, arrow);
        expect(keysInRows(), isTrue, reason: arrow.debugName);
      }
      expect(heardBeside, isEmpty);
      await written(tester, document);
    },
  );

  rowsTest(
    'an outside edit that moves the task closes the field, writing nothing',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 1);
      await tester.enterText(_edit, 'bee');

      // Above it, from outside: the field stays while the task is at its
      // line; this one moves it.
      const outside = '- [ ] new\n- [ ] a\n- [ ] b\n';
      await tester.runAsync(() async => File(file).writeAsStringSync(outside));
      await settleTodoIo(tester, () => document.text == outside);
      await tester.pump();

      expect(_edit, findsNothing);
      expect(keysInRows(), isTrue);
      expect(document.text, outside);
      await press(tester, LogicalKeyboardKey.enter);
      expect(document.text, outside);
      expect(await written(tester, document), outside);
    },
  );

  rowsTest(
    'an outside edit that removes the task closes the field',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 1);
      await tester.enterText(_edit, 'bee');

      const outside = '- [ ] a\n';
      await tester.runAsync(() async => File(file).writeAsStringSync(outside));
      await settleTodoIo(tester, () => document.text == outside);
      await tester.pump();

      expect(_edit, findsNothing);
      expect(keysInRows(), isTrue);
      expect(document.text, outside);
    },
  );

  rowsTest(
    'an outside edit on another line leaves the field open',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 0);
      await tester.enterText(_edit, 'aye');

      const outside = '- [ ] a\n- [x] b\n';
      await tester.runAsync(() async => File(file).writeAsStringSync(outside));
      await settleTodoIo(tester, () => document.text == outside);
      await tester.pump();
      expect(fieldFocused(tester), isTrue);

      await press(tester, LogicalKeyboardKey.enter);
      expect(document.text, '- [ ] aye\n- [x] b\n');
    },
  );

  rowsTest('a done task is edited under the fold too', '- [x] a\n', (
    tester,
    document,
  ) async {
    window.setTodoDoneOpen(true);
    await tester.pump();
    await editAt(tester, 0);
    await tester.enterText(_edit, 'aye');
    await press(tester, LogicalKeyboardKey.enter);

    expect(document.text, '- [x] aye\n');
  });

  rowsTest(
    'a heading over open and done tasks stands over both',
    '# Now\n- [ ] a\n- [x] b\n',
    (tester, document) async {
      window.setTodoDoneOpen(true);
      await tester.pump();

      expect(find.text('Now'), findsNWidgets(2));
    },
  );

  rowsTest('in a conflict the words take no press', '- [ ] a\n- [ ] b\n', (
    tester,
    document,
  ) async {
    document.edit('- [ ] mine\n- [ ] b\n');
    await runTodoIo(tester, () async {
      File(file).writeAsStringSync('- [ ] theirs\n- [ ] b\n');
      await document.flush();
    });
    await tester.pump();
    expect(document.state, isA<TodoConflict>());

    await tester.tap(_item(1));
    await tester.pump();
    await tester.pump();
    expect(_edit, findsNothing);
  });

  rowsTest(
    'a field open when the file goes into a conflict closes',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 1);
      await tester.enterText(_edit, 'bee');
      document.edit('- [ ] mine\n- [ ] b\n');
      await runTodoIo(tester, () async {
        File(file).writeAsStringSync('- [ ] theirs\n- [ ] b\n');
        await document.flush();
      });
      await tester.pump();
      expect(document.state, isA<TodoConflict>());

      expect(_edit, findsNothing);
      expect(keysInRows(), isTrue);
      expect(document.text, '- [ ] mine\n- [ ] b\n');

      // The conflict over, the field does not come back.
      document.keepMine();
      await tester.pump();
      expect(_edit, findsNothing);
      await press(tester, LogicalKeyboardKey.enter);
      expect(document.text, '- [ ] mine\n- [ ] b\n');
    },
  );

  rowsTest(
    'an outside tick of the task edited, the done folded, closes the field',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 0);
      await tester.enterText(_edit, 'typed');

      const outside = '- [x] a\n- [ ] b\n';
      await tester.runAsync(() async => File(file).writeAsStringSync(outside));
      await settleTodoIo(tester, () => document.text == outside);
      await tester.pump();

      expect(_edit, findsNothing);
      expect(keysInRows(), isTrue, reason: 'not left to a terminal');
      await press(tester, LogicalKeyboardKey.enter);
      expect(document.text, outside);
      // The rows going write nothing either.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(document.text, outside);
      expect(await written(tester, document), outside);
    },
  );

  rowsTest(
    'an outside tick of the task edited, the done open, leaves the field',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      window.setTodoDoneOpen(true);
      await tester.pump();
      await editAt(tester, 0);
      await tester.enterText(_edit, 'aye');

      const outside = '- [x] a\n- [ ] b\n';
      await tester.runAsync(() async => File(file).writeAsStringSync(outside));
      await settleTodoIo(tester, () => document.text == outside);
      await tester.pump();
      expect(fieldFocused(tester), isTrue);

      await press(tester, LogicalKeyboardKey.enter);
      expect(document.text, '- [x] aye\n- [ ] b\n');
    },
  );

  rowsTest(
    'the fold closed over the done task edited closes its field',
    '- [x] a\n',
    (tester, document) async {
      window.setTodoDoneOpen(true);
      await tester.pump();
      await editAt(tester, 0);
      await tester.enterText(_edit, 'aye');

      window.setTodoDoneOpen(false);
      await tester.pump();

      expect(_edit, findsNothing);
      expect(keysInRows(), isTrue);
      expect(document.text, '- [x] a\n');
    },
  );

  // The centre tells the window its place before the rows get the file of
  // the project come to, where «Done» may stand folded (task 521).
  rowsTest(
    'the project left, the words typed for its done task go to its file',
    '- [x] a\n- [ ] b\n',
    (tester, document) async {
      window.showPlace('/one');
      window.setTodoDoneOpen(true);
      await tester.pump();
      await editAt(tester, 0);
      await tester.enterText(_edit, 'aye');

      window.showPlace('/two');
      await tester.pump();

      expect(_edit, findsNothing);
      expect(document.text, '- [x] aye\n- [ ] b\n');
    },
  );

  rowsTest(
    'the project left, the comment typed for its done task goes to its file',
    '- [x] a\n\n  why\n- [ ] b\n',
    (tester, document) async {
      window.showPlace('/one');
      window.setTodoDoneOpen(true);
      await tester.pump();
      await noteAt(tester, 0);
      await tester.enterText(_noteEdit, 'mine');

      window.showPlace('/two');
      await tester.pump();

      expect(_noteEdit, findsNothing);
      expect(document.text, '- [x] a\n\n  mine\n- [ ] b\n');
    },
  );

  rowsTest(
    'a field left as it was does not touch the line',
    '- [ ]  a  \n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 0);
      await press(tester, LogicalKeyboardKey.enter);
      expect(document.text, '- [ ]  a  \n- [ ] b\n', reason: 'Enter');

      await editAt(tester, 0);
      after.requestFocus();
      // The keys go in a microtask, which the fake clock runs after the
      // frame.
      await tester.pump();
      await tester.pump();
      expect(_edit, findsNothing);
      expect(document.text, '- [ ]  a  \n- [ ] b\n', reason: 'the keys gone');
      expect(await written(tester, document), '- [ ]  a  \n- [ ] b\n');
    },
  );

  rowsTest(
    'the box of the task edited ticks it, its words written first',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 0);
      await tester.enterText(_edit, 'aye');

      await tester.tap(find.byKey(const Key('todo-box-0')));
      await tester.pump();

      expect(document.text, '- [x] aye\n- [ ] b\n');
      expect(_edit, findsNothing);
    },
  );

  rowsTest(
    'the box ticks a task just given words with a double space',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 0);
      await tester.enterText(_edit, 'a  b\tc');

      await tester.tap(find.byKey(const Key('todo-box-0')));
      await tester.pump();

      expect(document.text, '- [x] a b c\n- [ ] b\n');
    },
  );

  rowsTest(
    'a double press on the × takes one task away',
    '- [ ] a\n- [ ] b\n- [ ] c\n',
    (tester, document) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_item(0)));
      await tester.pump();
      final at = tester.getCenter(_remove(0));

      await tester.tapAt(at);
      await tester.pump();
      expect(
        _remove(0).hitTestable(),
        findsNothing,
        reason: 'b slid under the pointer',
      );
      await tester.tapAt(at);
      await tester.pump();
      expect(document.text, '- [ ] b\n- [ ] c\n');
      expect(_edit, findsNothing, reason: 'nor are its words opened');

      // The time of a double press over, away and back, the × is there
      // again.
      await tester.pump(kDoubleTapTimeout);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      await mouse.moveTo(tester.getCenter(_item(0)));
      await tester.pump();
      expect(_remove(0).hitTestable(), findsOneWidget);
    },
  );

  rowsTest(
    'a comment stands under the words, small and quiet, a line a paragraph',
    '- [ ] a\n\n  one\n  two\n\n  three\n- [ ] b\n',
    (tester, document) async {
      expect(_note(0), findsOneWidget);
      expect(_note(5), findsNothing, reason: 'b has none');
      final note = find.text('one two\nthree');
      expect(note, findsOneWidget);
      expect(
        tester.getTopLeft(note).dy - tester.getBottomLeft(_item(0)).dy,
        4,
        reason: 'a little under the words',
      );
      final style = tester.widget<Text>(note).textSpan!.style!;
      final line = style.fontSize! * style.height!;
      expect(
        tester.getSize(note).height,
        moreOrLessEquals(2 * line + 4, epsilon: 0.5),
        reason: 'paragraphs a line each, a little apart',
      );
      expect(
        todoNoteParagraph(tester, 0, 'three').top,
        greaterThan(todoNoteParagraph(tester, 0, 'one two').bottom),
      );
      expect(
        tester.getTopLeft(note).dy,
        greaterThan(tester.getBottomLeft(find.text('a')).dy - 1),
      );
      expect(
        tester.getTopLeft(note).dx,
        tester.getTopLeft(find.text('a')).dx,
        reason: 'where the words start',
      );
      expect(
        tester.getTopLeft(find.text('b')).dy,
        greaterThan(tester.getBottomLeft(note).dy - 1),
      );
      final theme = Theme.of(tester.element(note));
      expect(style.fontSize, theme.textTheme.bodySmall!.fontSize);
      expect(style.color, theme.colorScheme.onSurfaceVariant);
    },
  );

  rowsTest(
    'the comment of a done task stands under the fold, not struck through',
    '- [x] a\n\n  why\n',
    (tester, document) async {
      expect(find.text('why'), findsNothing, reason: 'folded');

      window.setTodoDoneOpen(true);
      await tester.pump();

      expect(find.text('why'), findsOneWidget);
      final style = tester.widget<Text>(find.text('why')).textSpan!.style!;
      expect(style.decoration, isNot(TextDecoration.lineThrough));
    },
  );

  rowsTest(
    'a press on the comment, Shift-Enter between two lines and Enter '
        'write two paragraphs',
    '- [ ] a\n\n  old\n- [ ] b\n',
    (tester, document) async {
      await noteAt(tester, 0);

      expect(_noteEdit, findsOneWidget);
      expect(_note(0), findsNothing);
      final field = tester.widget<TextField>(_noteEdit);
      expect(field.maxLines, isNull, reason: 'as tall as its lines');
      expect(noteTyped(tester).text, 'old');
      expect(
        noteTyped(tester).selection,
        const TextSelection.collapsed(offset: 3),
      );
      expect(noteFocused(tester), isTrue);

      // Shift-Enter is the rows', not the text input's: a new line at the
      // caret, whatever the platform's text input would make of the key.
      expect(await shiftEnter(tester), isTrue);
      expect(noteTyped(tester).text, 'old\n');
      expect(
        noteTyped(tester).selection,
        const TextSelection.collapsed(offset: 4),
      );
      expect(_noteEdit, findsOneWidget);
      expect(noteFocused(tester), isTrue);
      expect(document.text, '- [ ] a\n\n  old\n- [ ] b\n');

      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'old\nnew',
          selection: TextSelection.collapsed(offset: 7),
        ),
      );
      await tester.pump();
      expect(await enter(tester), isTrue);

      expect(_noteEdit, findsNothing);
      expect(keysInRows(), isTrue);
      expect(document.text, '- [ ] a\n\n  old\n\n  new\n- [ ] b\n');
      expect(find.text('old\nnew'), findsOneWidget);
      expect(
        await written(tester, document),
        '- [ ] a\n\n  old\n\n  new\n- [ ] b\n',
      );
    },
  );

  rowsTest(
    'the keys going elsewhere put the comment in the file',
    '- [ ] a\n\n  old\n',
    (tester, document) async {
      await noteAt(tester, 0);
      await tester.enterText(_noteEdit, 'new');

      after.requestFocus();
      await tester.pump();

      expect(document.text, '- [ ] a\n\n  new\n');
      expect(_noteEdit, findsNothing);
      expect(after.hasFocus, isTrue, reason: 'the keys went where they were');
    },
  );

  rowsTest(
    'Escape leaves the comment as it was',
    '- [ ] a\n\n  old\n- [ ] b\n',
    (tester, document) async {
      await noteAt(tester, 0);
      await tester.enterText(_noteEdit, 'new');
      await press(tester, LogicalKeyboardKey.escape);

      expect(_noteEdit, findsNothing);
      expect(keysInRows(), isTrue);
      expect(find.text('old'), findsOneWidget);
      expect(document.text, '- [ ] a\n\n  old\n- [ ] b\n');
      expect(await written(tester, document), '- [ ] a\n\n  old\n- [ ] b\n');
    },
  );

  rowsTest(
    'an empty comment field takes the comment away',
    '- [ ] a\n\n  old\n- [ ] b\n',
    (tester, document) async {
      await noteAt(tester, 0);
      await tester.enterText(_noteEdit, ' \n ');
      await enter(tester);

      expect(document.text, '- [ ] a\n- [ ] b\n');
      expect(_note(0), findsNothing);
      expect(await written(tester, document), '- [ ] a\n- [ ] b\n');
    },
  );

  rowsTest(
    'a comment field left as it was does not touch the file',
    '- [ ] a\n\n  one\n  two\n',
    (tester, document) async {
      await noteAt(tester, 0);
      await enter(tester);
      expect(_noteEdit, findsNothing);
      expect(document.text, '- [ ] a\n\n  one\n  two\n');
    },
  );

  rowsTest(
    'Shift-Enter in the words writes them and opens the comment field',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 0);
      await tester.enterText(_edit, 'aye');
      expect(await shiftEnter(tester), isTrue);

      expect(document.text, '- [ ] aye\n- [ ] b\n');
      expect(_edit, findsNothing);
      expect(_noteEdit, findsOneWidget);
      expect(noteFocused(tester), isTrue);
      expect(noteTyped(tester).text, '');
      expect(find.text('Comment'), findsOneWidget, reason: 'the hint');

      await tester.enterText(_noteEdit, 'why');
      await enter(tester);
      expect(document.text, '- [ ] aye\n\n  why\n- [ ] b\n');
    },
  );

  rowsTest(
    'Shift-Enter in the middle of the words cuts them, the rest first in the '
        'comment, and Backspace at its start joins them again',
    '- [ ] buy milk\n\n  old\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 0);
      wordsTyped(tester).selection = const TextSelection.collapsed(offset: 4);
      expect(await shiftEnter(tester), isTrue);

      expect(document.text, '- [ ] buy\n\n  milk\n\n  old\n- [ ] b\n');
      expect(_edit, findsNothing);
      expect(noteFocused(tester), isTrue);
      expect(noteTyped(tester).text, 'milk\nold');
      expect(
        noteTyped(tester).selection,
        const TextSelection.collapsed(offset: 0),
      );

      expect(await backspace(tester), isTrue);

      expect(document.text, '- [ ] buy milk\n\n  old\n- [ ] b\n');
      expect(_noteEdit, findsNothing);
      expect(fieldFocused(tester), isTrue);
      expect(wordsTyped(tester).text, 'buy milk');
      expect(
        wordsTyped(tester).selection,
        const TextSelection.collapsed(offset: 4),
        reason: 'where the paragraph begins',
      );
      expect(
        await written(tester, document),
        '- [ ] buy milk\n\n  old\n- [ ] b\n',
      );
    },
  );

  rowsTest(
    'Up on the first line of the comment goes to the words, the caret as far '
        'into them',
    '- [ ] abcdef\n\n  one\n\n  two\n- [ ] b\n',
    (tester, document) async {
      await noteAt(tester, 0);
      expect(noteTyped(tester).selection.baseOffset, 7);

      await up(tester);
      expect(_noteEdit, findsOneWidget, reason: 'up a line in the comment');
      expect(_edit, findsNothing);
      expect(noteTyped(tester).selection.baseOffset, 3);

      await up(tester);
      expect(_noteEdit, findsNothing);
      expect(fieldFocused(tester), isTrue);
      expect(wordsTyped(tester).text, 'abcdef');
      expect(
        wordsTyped(tester).selection,
        const TextSelection.collapsed(offset: 3),
      );
      expect(document.text, '- [ ] abcdef\n\n  one\n\n  two\n- [ ] b\n');
    },
  );

  rowsTest(
    'Down in the words writes them and goes to the comment, the caret as far '
        'into its first paragraph',
    '- [ ] abcdef\n\n  one\n\n  two\n',
    (tester, document) async {
      await editAt(tester, 0);
      await tester.enterText(_edit, 'abcdefg');
      wordsTyped(tester).selection = const TextSelection.collapsed(offset: 2);
      expect(await down(tester), isTrue);

      expect(document.text, '- [ ] abcdefg\n\n  one\n\n  two\n');
      expect(_edit, findsNothing);
      expect(noteFocused(tester), isTrue);
      expect(noteTyped(tester).text, 'one\ntwo');
      expect(
        noteTyped(tester).selection,
        const TextSelection.collapsed(offset: 2),
      );

      await up(tester);
      wordsTyped(tester).selection = const TextSelection.collapsed(offset: 6);
      await down(tester);
      expect(
        noteTyped(tester).selection,
        const TextSelection.collapsed(offset: 3),
        reason: 'the end of a shorter first paragraph',
      );
    },
  );

  rowsTest(
    'Down on a task with no comment opens an empty one',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 0);
      expect(await down(tester), isTrue);

      expect(noteFocused(tester), isTrue);
      expect(noteTyped(tester).text, '');
      expect(document.text, '- [ ] a\n- [ ] b\n');

      await tester.enterText(_noteEdit, 'why');
      await enter(tester);
      expect(document.text, '- [ ] a\n\n  why\n- [ ] b\n');
    },
  );

  rowsTest(
    'Down in the words of a task whose comment the app does not edit stays',
    '- [ ] a\n\n  > quoted\n',
    (tester, document) async {
      await editAt(tester, 0);
      await down(tester);

      expect(fieldFocused(tester), isTrue);
      expect(_noteEdit, findsNothing);
    },
  );

  rowsTest(
    'a press on the comment puts the caret where it lands',
    '- [ ] a\n\n  one\n\n  two\n',
    (tester, document) async {
      await tester.tapAt(
        todoNoteParagraph(tester, 0, 'two').topLeft + const Offset(1, 4),
      );
      await tester.pump();
      await tester.pump();
      expect(noteFocused(tester), isTrue);
      expect(
        noteTyped(tester).selection,
        const TextSelection.collapsed(offset: 4),
        reason: 'the start of the second paragraph',
      );

      await press(tester, LogicalKeyboardKey.escape);
      await tester.tapAt(
        todoNoteParagraph(tester, 0, 'one').topRight + const Offset(40, 4),
      );
      await tester.pump();
      await tester.pump();
      expect(
        noteTyped(tester).selection,
        const TextSelection.collapsed(offset: 3),
        reason: 'right of the first line: its end',
      );
    },
  );

  /// A point on the screen just right of [offset] in the words shown at
  /// [line].
  Offset wordsAt(WidgetTester tester, int line, int offset) {
    final shown = tester.renderObject<RenderParagraph>(
      find.descendant(of: _item(line), matching: find.byType(RichText)),
    );
    final caret = shown.getOffsetForCaret(
      TextPosition(offset: offset),
      Rect.zero,
    );
    return shown.localToGlobal(caret) + const Offset(1, 4);
  }

  /// The owner's word of 2026-10-30: «при нажатии на заголовок курсор туда,
  /// куда нажали. как в комментарии».
  rowsTest(
    'a press on the words puts the caret where it lands',
    '- [ ] one two three\n',
    (tester, document) async {
      await tester.tapAt(wordsAt(tester, 0, 4));
      await tester.pump();
      await tester.pump();
      expect(fieldFocused(tester), isTrue);
      expect(
        wordsTyped(tester).selection,
        const TextSelection.collapsed(offset: 4),
        reason: 'the start of the second word',
      );

      await press(tester, LogicalKeyboardKey.escape);
      await tester.tapAt(tester.getTopRight(_item(0)) + const Offset(-6, 6));
      await tester.pump();
      await tester.pump();
      expect(
        wordsTyped(tester).selection,
        const TextSelection.collapsed(offset: 13),
        reason: 'right of the words: their end',
      );
    },
  );

  /// The owner's word of 2026-10-30: «пусть заголовок открывается сразу
  /// как в комментарии».
  rowsTest(
    'the words open as the press goes down, with no splash',
    '- [ ] one two\n',
    (tester, document) async {
      expect(
        find.ancestor(of: _item(0), matching: find.byType(InkWell)),
        findsNothing,
      );
      final gesture = await tester.startGesture(wordsAt(tester, 0, 4));
      await tester.pump();
      await tester.pump();

      expect(fieldFocused(tester), isTrue, reason: 'the press still down');
      expect(
        wordsTyped(tester).selection,
        const TextSelection.collapsed(offset: 4),
      );
      await gesture.up();
      await tester.pump();
      expect(fieldFocused(tester), isTrue);
    },
  );

  rowsTest(
    'a press going down on words writes the words open over them',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 0);
      await tester.enterText(find.byKey(const Key('todo-edit')), 'aa');
      await tester.pump();

      final gesture = await tester.startGesture(wordsAt(tester, 1, 1));
      await tester.pump();
      await tester.pump();

      expect(document.text, '- [ ] aa\n- [ ] b\n');
      expect(fieldFocused(tester), isTrue);
      expect(wordsTyped(tester).text, 'b');
      await gesture.up();
      await tester.pump();
    },
  );

  rowsTest(
    'a press on the words puts the caret where it went down though the '
        'comment over them goes first',
    '- [ ] a\n\n  old\n- [ ] four five\n',
    (tester, document) async {
      await noteAt(tester, 0);
      await tester.enterText(_noteEdit, '');
      await tester.pump();

      await tester.tapAt(wordsAt(tester, 3, 5));
      await tester.pump();
      await tester.pump();

      expect(document.text, '- [ ] a\n- [ ] four five\n');
      expect(fieldFocused(tester), isTrue);
      expect(wordsTyped(tester).text, 'four five');
      expect(
        wordsTyped(tester).selection,
        const TextSelection.collapsed(offset: 5),
      );
    },
  );

  /// The owner's word of 2026-10-30: «указатель на палец на комментарии
  /// менять не надо. пусть будет обычный курсор».
  rowsTest('the pointer over a comment stays as it is', '- [ ] a\n\n  why\n', (
    tester,
    document,
  ) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(_note(0)));
    addTearDown(mouse.removePointer);
    await tester.pump();
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      isNot(SystemMouseCursors.click),
    );
  });

  // 'one two three four' stands on the first line of the 277 points the
  // words have, and 'five six seven eight' from offset 19 on the second.
  const long = 'one two three four five six seven eight';

  rowsTest(
    'Down goes to the comment from the last line of the words, and on the '
        'lines over it down the words',
    '- [ ] $long\n\n  why\n',
    (tester, document) async {
      await editAt(tester, 0);
      wordsTyped(tester).selection = const TextSelection.collapsed(offset: 2);
      await down(tester);
      expect(fieldFocused(tester), isTrue, reason: 'the first line');
      expect(_noteEdit, findsNothing);

      wordsTyped(tester).selection = const TextSelection.collapsed(offset: 21);
      expect(await down(tester), isTrue);
      expect(noteFocused(tester), isTrue);
      expect(
        noteTyped(tester).selection,
        const TextSelection.collapsed(offset: 2),
        reason: 'under where it stood on the last line',
      );
    },
  );

  rowsTest(
    'Up from the comment goes to the last line of the words, over where it '
        'stood',
    '- [ ] $long\n\n  why\n',
    (tester, document) async {
      await noteAt(tester, 0);
      noteTyped(tester).selection = const TextSelection.collapsed(offset: 1);
      expect(await up(tester), isTrue);

      expect(fieldFocused(tester), isTrue);
      expect(
        wordsTyped(tester).selection,
        const TextSelection.collapsed(offset: 20),
      );
    },
  );

  rowsTest(
    'the comment opens as the press goes down, with no splash',
    '- [ ] a\n\n  why\n',
    (tester, document) async {
      expect(
        find.ancestor(of: _note(0), matching: find.byType(InkWell)),
        findsNothing,
      );
      final gesture = await tester.startGesture(
        tester.getTopLeft(_note(0)) + const Offset(1, 4),
      );
      await tester.pump();
      await tester.pump();

      expect(noteFocused(tester), isTrue, reason: 'the press still down');
      expect(
        noteTyped(tester).selection,
        const TextSelection.collapsed(offset: 0),
      );
      await gesture.up();
      await tester.pump();
      expect(noteFocused(tester), isTrue);
    },
  );

  rowsTest(
    'a press going down on a comment opens it though the field open over it '
        'writes lines first',
    '- [ ] a\n\n  one\n- [ ] b\n\n  two\n',
    (tester, document) async {
      await noteAt(tester, 0);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'one\nmore',
          selection: TextSelection.collapsed(offset: 8),
        ),
      );
      await tester.pump();

      final gesture = await tester.startGesture(
        tester.getTopLeft(_note(3)) + const Offset(1, 4),
      );
      await tester.pump();
      await tester.pump();

      expect(document.text, '- [ ] a\n\n  one\n\n  more\n- [ ] b\n\n  two\n');
      expect(noteFocused(tester), isTrue);
      expect(noteTyped(tester).text, 'two');
      await gesture.up();
      await tester.pump();
    },
  );

  rowsTest(
    'Up from the comment writes it, and stops at the end of short words',
    '- [ ] a\n\n  old\n',
    (tester, document) async {
      await noteAt(tester, 0);
      await tester.enterText(_noteEdit, 'new one');
      await up(tester);

      expect(document.text, '- [ ] a\n\n  new one\n');
      expect(fieldFocused(tester), isTrue);
      expect(
        wordsTyped(tester).selection,
        const TextSelection.collapsed(offset: 1),
      );
    },
  );

  rowsTest(
    'Shift-Enter over a selection cuts it out',
    '- [ ] one two three\n',
    (tester, document) async {
      await editAt(tester, 0);
      wordsTyped(tester).selection = const TextSelection(
        baseOffset: 3,
        extentOffset: 8,
      );
      expect(await shiftEnter(tester), isTrue);

      expect(document.text, '- [ ] one\n\n  three\n');
      expect(noteTyped(tester).text, 'three');
    },
  );

  rowsTest(
    'Shift-Enter at the end of the words opens a new first paragraph',
    '- [ ] a\n\n  old\n',
    (tester, document) async {
      await editAt(tester, 0);
      expect(await shiftEnter(tester), isTrue);

      expect(document.text, '- [ ] a\n\n  old\n');
      expect(noteTyped(tester).text, '\nold');
      expect(
        noteTyped(tester).selection,
        const TextSelection.collapsed(offset: 0),
      );

      noteTyped(tester).value = const TextEditingValue(
        text: 'new\nold',
        selection: TextSelection.collapsed(offset: 3),
      );
      await enter(tester);
      expect(document.text, '- [ ] a\n\n  new\n\n  old\n');
    },
  );

  rowsTest(
    'Shift-Enter at the end and Backspace leave the task as it was',
    '- [ ] a\n\n  old\n',
    (tester, document) async {
      await editAt(tester, 0);
      await shiftEnter(tester);
      expect(await backspace(tester), isTrue);

      expect(document.text, '- [ ] a\n\n  old\n');
      expect(fieldFocused(tester), isTrue);
      expect(wordsTyped(tester).text, 'a');
      expect(
        wordsTyped(tester).selection,
        const TextSelection.collapsed(offset: 1),
      );
    },
  );

  rowsTest(
    'Shift-Enter at the start of the words cuts nothing',
    '- [ ] a b\n',
    (tester, document) async {
      await editAt(tester, 0);
      wordsTyped(tester).selection = const TextSelection.collapsed(offset: 0);
      expect(await shiftEnter(tester), isTrue);

      expect(document.text, '- [ ] a b\n');
      expect(noteTyped(tester).text, '');
      expect(noteFocused(tester), isTrue);
    },
  );

  rowsTest(
    'Backspace at the start of a comment of one paragraph joins it whole',
    '- [ ] a\n\n  b c\n- [ ] d\n',
    (tester, document) async {
      await noteAt(tester, 0);
      noteTyped(tester).selection = const TextSelection.collapsed(offset: 0);
      expect(await backspace(tester), isTrue);

      expect(document.text, '- [ ] a b c\n- [ ] d\n');
      expect(wordsTyped(tester).text, 'a b c');
      expect(
        wordsTyped(tester).selection,
        const TextSelection.collapsed(offset: 2),
      );
    },
  );

  rowsTest(
    'Backspace anywhere else in the comment is the field\'s',
    '- [ ] a\n\n  bc\n',
    (tester, document) async {
      await noteAt(tester, 0);
      noteTyped(tester).selection = const TextSelection.collapsed(offset: 1);
      await backspace(tester);

      expect(_noteEdit, findsOneWidget);
      expect(_edit, findsNothing);
      expect(document.text, '- [ ] a\n\n  bc\n');

      noteTyped(tester).selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 1,
      );
      await backspace(tester);
      expect(_noteEdit, findsOneWidget, reason: 'a selection is deleted');
      expect(document.text, '- [ ] a\n\n  bc\n');
    },
  );

  rowsTest(
    'one field at a time: the words opened write the comment',
    '- [ ] a\n\n  old\n- [ ] b\n',
    (tester, document) async {
      await noteAt(tester, 0);
      await tester.enterText(_noteEdit, 'new');

      await editAt(tester, 3);

      expect(_noteEdit, findsNothing);
      expect(fieldFocused(tester), isTrue);
      expect(document.text, '- [ ] a\n\n  new\n- [ ] b\n');
    },
  );

  rowsTest(
    'one field at a time: a comment below words that grew a line opens',
    '- [ ] a\n- [ ] b\n\n  old\n',
    (tester, document) async {
      await editAt(tester, 0);
      final long = List.filled(20, 'word').join(' ');
      await tester.enterText(_edit, long);

      await noteAt(tester, 1);

      expect(_edit, findsNothing);
      expect(document.text, startsWith('- [ ] word'));
      expect(document.text.split('\n')[2], '- [ ] b', reason: 'b moved down');
      expect(noteFocused(tester), isTrue);
      expect(noteTyped(tester).text, 'old');
      await tester.enterText(_noteEdit, 'new');
      await enter(tester);
      expect(document.text, endsWith('- [ ] b\n\n  new\n'));
    },
  );

  rowsTest(
    'one field at a time: the comment of the task whose words are open',
    '- [ ] a\n\n  old\n',
    (tester, document) async {
      await editAt(tester, 0);
      await tester.enterText(_edit, 'aye');

      await noteAt(tester, 0);

      expect(document.text, '- [ ] aye\n\n  old\n');
      expect(_edit, findsNothing);
      expect(noteFocused(tester), isTrue);
      await tester.enterText(_noteEdit, 'new');
      await enter(tester);
      expect(document.text, '- [ ] aye\n\n  new\n');
    },
  );

  rowsTest(
    'a comment the app does not edit opens no field',
    '- [ ] a\n\n      code\n- [ ] b\n',
    (tester, document) async {
      expect(_note(0), findsOneWidget);
      await noteAt(tester, 0);

      expect(_noteEdit, findsNothing);
      expect(document.text, '- [ ] a\n\n      code\n- [ ] b\n');
    },
  );

  rowsTest(
    'Tab, Shift-Tab and the arrows in the comment field keep the keys',
    '- [ ] a\n\n  one\n\n  two\n',
    (tester, document) async {
      await noteAt(tester, 0);
      final typed = noteTyped(tester);
      expect(typed.text, 'one\ntwo');

      await tabs(tester);
      expect(noteFocused(tester), isTrue, reason: 'Tab and Shift-Tab');
      expect(typed.text, 'one\ntwo');

      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(typed.selection, const TextSelection.collapsed(offset: 6));
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(noteFocused(tester), isTrue);
      expect(typed.selection.baseOffset, lessThan(4), reason: 'line one');
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(noteFocused(tester), isTrue);
      expect(heardBeside, isEmpty);
      expect(document.text, '- [ ] a\n\n  one\n\n  two\n');

      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(fieldFocused(tester), isTrue, reason: 'up from line one: words');
      expect(heardBeside, isEmpty);
      await press(tester, LogicalKeyboardKey.escape);
      await noteAt(tester, 0);

      await press(tester, LogicalKeyboardKey.escape);
      await tabs(tester);
      expect(keysInRows(), isTrue, reason: 'Tab and Shift-Tab after Escape');
      expect(heardBeside, isEmpty);
    },
  );

  rowsTest(
    'an outside edit of the comment closes its field, writing nothing',
    '- [ ] a\n\n  old\n',
    (tester, document) async {
      await noteAt(tester, 0);
      await tester.enterText(_noteEdit, 'mine');

      const outside = '- [ ] a\n\n  theirs\n';
      await tester.runAsync(() async => File(file).writeAsStringSync(outside));
      await settleTodoIo(tester, () => document.text == outside);
      await tester.pump();

      expect(_noteEdit, findsNothing);
      expect(keysInRows(), isTrue);
      await enter(tester);
      expect(document.text, outside);
      expect(await written(tester, document), outside);
    },
  );

  rowsTest(
    'an outside edit that leaves the comment for no field closes it',
    '- [ ] a\n\n  old\n',
    (tester, document) async {
      await noteAt(tester, 0);
      await tester.enterText(_noteEdit, 'mine');

      const outside = '- [ ] a\n\n  old\n      code\n';
      await tester.runAsync(() async => File(file).writeAsStringSync(outside));
      await settleTodoIo(tester, () => document.text == outside);
      await tester.pump();

      expect(_noteEdit, findsNothing);
      expect(keysInRows(), isTrue);
      expect(document.text, outside);
    },
  );

  rowsTest(
    'a comment field open when the file goes into a conflict closes',
    '- [ ] a\n\n  old\n- [ ] b\n',
    (tester, document) async {
      await noteAt(tester, 0);
      await tester.enterText(_noteEdit, 'new');
      document.edit('- [ ] a\n\n  old\n- [ ] mine\n');
      await runTodoIo(tester, () async {
        File(file).writeAsStringSync('- [ ] a\n\n  old\n- [ ] theirs\n');
        await document.flush();
      });
      await tester.pump();
      expect(document.state, isA<TodoConflict>());

      expect(_noteEdit, findsNothing);
      expect(keysInRows(), isTrue);
      document.keepMine();
      await tester.pump();
      expect(_noteEdit, findsNothing);
      await enter(tester);
      expect(document.text, '- [ ] a\n\n  old\n- [ ] mine\n');
    },
  );

  rowsTest(
    'an outside tick of the task, the done folded, closes its comment field',
    '- [ ] a\n\n  old\n',
    (tester, document) async {
      await noteAt(tester, 0);
      await tester.enterText(_noteEdit, 'new');

      const outside = '- [x] a\n\n  old\n';
      await tester.runAsync(() async => File(file).writeAsStringSync(outside));
      await settleTodoIo(tester, () => document.text == outside);
      await tester.pump();

      expect(_noteEdit, findsNothing);
      expect(keysInRows(), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(document.text, outside, reason: 'nor do the rows going write');
    },
  );

  // A comment its field writes moves the lines below it: grown by a
  // paragraph, or taken away with its blank line. A press that went down on
  // a task below is that task's, whether the rows are built again before it
  // comes up or not.
  const shifting =
      '- [ ] a\n- [ ] b\n\n  why\n- [ ] c\n- [ ] d\n- [ ] e\n\n  how\n'
      '- [ ] f\n';
  for (final (how, typed, comment) in [
    ('grows', 'why\nbecause', '\n  why\n\n  because\n'),
    ('goes', '', ''),
  ]) {
    final moved =
        '- [ ] a\n- [ ] b\n$comment- [ ] c\n- [ ] d\n- [ ] e\n\n  how\n'
        '- [ ] f\n';
    for (final slow in [true, false]) {
      final when = slow ? 'a frame later' : 'in the same frame';

      /// The comment of b in its field, typed, and a mouse over the rows.
      Future<TestGesture> typedAbove(WidgetTester tester) async {
        await noteAt(tester, 1);
        await tester.enterText(_noteEdit, typed);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: Offset.zero);
        return mouse;
      }

      /// A click at [at]: the comment is written as it goes down.
      Future<void> click(
        WidgetTester tester,
        TestGesture mouse,
        Offset at,
      ) async {
        await mouse.down(at);
        if (slow) {
          // Two frames: the rows, then what the pointer is over, built again.
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
        }
        await mouse.up();
        await tester.pump();
        await tester.pump();
      }

      rowsTest(
        'the box of a task below a comment that $how, $when, is its own',
        shifting,
        (tester, document) async {
          final mouse = await typedAbove(tester);
          await click(tester, mouse, tester.getCenter(_box(6)));

          expect(document.text, moved.replaceFirst('- [ ] e', '- [x] e'));
        },
      );

      rowsTest(
        'the × of a task below a comment that $how, $when, is its own',
        shifting,
        (tester, document) async {
          final mouse = await typedAbove(tester);
          await mouse.moveTo(tester.getCenter(_item(6)));
          await tester.pump();
          await click(tester, mouse, tester.getCenter(_remove(6)));

          expect(document.text, moved.replaceFirst('- [ ] e\n\n  how\n', ''));
        },
      );

      rowsTest(
        'the words of a task below a comment that $how, $when, are its own',
        shifting,
        (tester, document) async {
          final mouse = await typedAbove(tester);
          await click(tester, mouse, tester.getCenter(_item(6)));

          expect(tester.widget<TextField>(_edit).controller!.text, 'e');
          expect(fieldFocused(tester), isTrue);
          await tester.enterText(_edit, 'eh');
          await press(tester, LogicalKeyboardKey.enter);
          expect(document.text, moved.replaceFirst('- [ ] e\n', '- [ ] eh\n'));
        },
      );

      rowsTest(
        'the comment of a task below a comment that $how, $when, is its own',
        shifting,
        (tester, document) async {
          final mouse = await typedAbove(tester);
          await click(tester, mouse, tester.getCenter(_note(6)));

          expect(noteTyped(tester).text, 'how');
          expect(noteFocused(tester), isTrue);
          await tester.enterText(_noteEdit, 'now');
          await enter(tester);
          expect(document.text, moved.replaceFirst('  how', '  now'));
        },
      );
    }
  }

  rowsTest(
    'a slow press on a × its row slid from under keeps the × to its task',
    '- [ ] a\n- [ ] b\n\n  why\n- [ ] c\n- [ ] d\n',
    (tester, document) async {
      await noteAt(tester, 1);
      await tester.enterText(_noteEdit, '');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_item(5)));
      await tester.pump();
      final at = tester.getCenter(_remove(5));

      await mouse.down(at);
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(
        tester.getRect(find.byKey(const Key('todo-box-3'))).contains(at),
        isFalse,
        reason: 'd slid up from under the pointer',
      );
      await mouse.up();
      await tester.pump();

      expect(document.text, '- [ ] a\n- [ ] b\n- [ ] c\n');
      await tester.pump();
      expect(_remove(2), findsNothing, reason: 'the press over, it goes');
    },
  );

  for (final (field, from, to) in [
    ('words', 'note\n- [ ] a\n- [ ] b\n', '- [ ] z\n- [ ] a\n- [ ] b\n'),
    ('words', '- [ ] z\n- [ ] a\n- [ ] b\n', '## z\n- [ ] a\n- [ ] b\n'),
    ('comment', 'note\n- [ ] a\n\n  old\n', '- [ ] z\n- [ ] a\n\n  old\n'),
  ]) {
    rowsTest(
      'the $field field keeps its input when a task comes or goes above its '
      'line (${from.split('\n').first} → ${to.split('\n').first})',
      from,
      (tester, document) async {
        final comment = field == 'comment';
        final edit = comment ? _noteEdit : _edit;
        if (comment) {
          await noteAt(tester, 1);
        } else {
          await editAt(tester, 1);
        }
        await tester.enterText(edit, 'mine');

        document.edit(to);
        await tester.pump();
        await tester.pump();

        expect(edit, findsOneWidget);
        expect(tester.testTextInput.hasAnyClients, isTrue);
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: 'mine too',
            selection: TextSelection.collapsed(offset: 8),
          ),
        );
        await tester.pump();
        if (comment) {
          await enter(tester);
          expect(document.text, to.replaceFirst('  old', '  mine too'));
        } else {
          await press(tester, LogicalKeyboardKey.enter);
          expect(document.text, to.replaceFirst('- [ ] a', '- [ ] mine too'));
        }
      },
    );
  }

  rowsTest(
    'a task come above the one under the pointer moves its × with the pointer',
    'note\n- [ ] a\n- [ ] b\n',
    (tester, document) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      final at = tester.getCenter(_item(1));
      await mouse.moveTo(at);
      await tester.pump();
      expect(_remove(1), findsOneWidget);

      document.edit('- [ ] z\n- [ ] a\n- [ ] b\n');
      await tester.pump();
      await tester.pump();

      // The × stands on the row the pointer is over, whichever task that is.
      final crosses = find.byWidgetPredicate(
        (widget) => '${widget.key}'.contains('todo-remove-'),
      );
      expect(crosses, findsOneWidget);
      final under = [
        for (var line = 0; line < 3; line++)
          if (tester.getRect(_item(line)).inflate(2).contains(at)) line,
      ].single;
      expect(_remove(under), findsOneWidget);
    },
  );

  rowsTest(
    'a double press on the × with a done task next in the file takes one',
    '- [ ] a\n- [x] d\n- [ ] b\n- [ ] c\n',
    (tester, document) async {
      window.setTodoDoneOpen(true);
      await tester.pump();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_item(0)));
      await tester.pump();
      final at = tester.getCenter(_remove(0));

      await mouse.down(at);
      await mouse.up();
      for (var frame = 0; frame < 3; frame++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(document.text, '- [x] d\n- [ ] b\n- [ ] c\n');
      await mouse.down(at);
      await mouse.up();
      await tester.pump();

      expect(document.text, '- [x] d\n- [ ] b\n- [ ] c\n', reason: 'b stays');
    },
  );

  /// A mouse over the rows, at [at].
  Future<TestGesture> mouseAt(WidgetTester tester, Offset at) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(at);
    await tester.pump();
    return mouse;
  }

  /// A double click at [at], the first click down and up in one frame, as a
  /// trackpad's tap gives it, a few frames before the second.
  Future<void> doubleClick(
    WidgetTester tester,
    TestGesture mouse,
    Offset at,
  ) async {
    await mouse.down(at);
    await mouse.up();
    for (var frame = 0; frame < 3; frame++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    await mouse.down(at);
    await mouse.up();
    await tester.pump();
  }

  rowsTest(
    'a double click on a × as the comment above is emptied takes one task',
    '- [ ] a\n- [ ] b\n\n  why\n- [ ] c\n- [ ] d\n- [ ] e\n- [ ] f\n- [ ] g\n',
    (tester, document) async {
      await noteAt(tester, 1);
      await tester.enterText(_noteEdit, '');
      final mouse = await mouseAt(tester, tester.getCenter(_item(5)));

      await doubleClick(tester, mouse, tester.getCenter(_remove(5)));

      expect(
        document.text,
        '- [ ] a\n- [ ] b\n- [ ] c\n- [ ] e\n- [ ] f\n- [ ] g\n',
      );
    },
  );

  rowsTest(
    'two clicks on the × further apart than a double one take two tasks',
    '- [ ] a\n- [ ] b\n- [ ] c\n',
    (tester, document) async {
      final mouse = await mouseAt(tester, tester.getCenter(_item(0)));
      final at = tester.getCenter(_remove(0));
      await mouse.down(at);
      await mouse.up();
      await tester.pump();
      expect(document.text, '- [ ] b\n- [ ] c\n');

      // The time over, the × of the row the pointer comes on takes the
      // press. The × stands over the row, in the room over the first task:
      // the pointer held still there is on no row.
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 20));
      await mouse.moveTo(tester.getCenter(_item(0)));
      await tester.pump();
      await tester.pump();
      expect(_remove(0).hitTestable(), findsOneWidget);
      await mouse.down(tester.getCenter(_remove(0)));
      await mouse.up();
      await tester.pump();

      expect(document.text, '- [ ] c\n');
    },
  );

  /// The owner's word of 2026-10-30: «у заголовка при наведении появляются
  /// кнопки и из-за этого весь текст перестраивается».
  rowsTest(
    'the words keep their width and their lines under the pointer',
    '- [ ] one two three four five six seven eight nine ten\n',
    (tester, document) async {
      RenderParagraph shown() => tester.renderObject<RenderParagraph>(
        find.descendant(of: _item(0), matching: find.byType(RichText)),
      );

      /// Where the words end in their text: the line they end on.
      Offset end() => shown().getOffsetForCaret(
        TextPosition(offset: shown().text.toPlainText().length),
        Rect.zero,
      );
      final size = shown().size;
      final ending = end();
      expect(ending.dy, greaterThan(0), reason: 'the words wrap');

      await mouseAt(tester, tester.getCenter(_item(0)));
      expect(_remove(0), findsOneWidget);
      expect(shown().size, size);
      expect(end(), ending);
    },
  );

  /// The owner's word of 2026-10-30: «пусть будут кнопки выше заголовка
  /// справа. надо только первой задаче дать место для них».
  rowsTest(
    'the buttons stand on a tab over the right end of the words, over the '
        'row above',
    '- [ ] a\n- [ ] $_fullLine\n',
    (tester, document) async {
      await mouseAt(tester, tester.getCenter(_item(1)));
      final row = tester.getRect(find.byKey(const ValueKey('todo-row-1')));
      final cross = tester.getRect(_remove(1));
      final bubble = tester.getRect(_comment(1));
      expect(cross.bottom, lessThanOrEqualTo(row.top));
      expect(row.right - cross.right, lessThan(12), reason: 'at the right');
      expect(bubble.right, lessThanOrEqualTo(cross.left + 1));
      expect(
        cross.center.dy,
        greaterThan(tester.getRect(_item(0)).top),
        reason: 'over the row above',
      );
    },
  );

  rowsTest(
    'the first task has room over it for its tab',
    '- [ ] $_fullLine\n',
    (tester, document) async {
      final rows = tester.getRect(find.byType(TodoRows));
      final top = tester.getRect(_item(0)).top;
      await mouseAt(tester, tester.getCenter(_item(0)));
      final cross = tester.getRect(_remove(0));
      expect(cross.top, greaterThanOrEqualTo(rows.top));
      expect(cross.bottom, lessThanOrEqualTo(top));
      expect(_remove(0).hitTestable(), findsOneWidget);
    },
  );

  /// The owner's word of 2026-11-01: «вычислять, поместятся ли у задач
  /// кнопки в самой строке, чтобы переносить кнопки наверх только для тех
  /// задач, где они не помещаются».
  rowsTest(
    'a task whose first line leaves room stands its buttons in that line, at '
        'its right end',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await mouseAt(tester, tester.getCenter(_item(1)));
      final row = tester.getRect(find.byKey(const ValueKey('todo-row-1')));
      final cross = tester.getRect(_remove(1));
      final words = tester.getRect(_item(1));
      expect(cross.top, greaterThanOrEqualTo(row.top), reason: 'in the row');
      expect(cross.bottom, lessThanOrEqualTo(row.bottom));
      expect(row.right - cross.right, lessThan(12), reason: 'at the right');
      expect(
        tester.getRect(_comment(1)).left,
        greaterThan(words.left + 20),
        reason: 'clear of the words',
      );
      expect(_remove(1).hitTestable(), findsOneWidget);
    },
  );

  rowsTest(
    'the tab over the row above holds its row, and its × takes its own task',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      final mouse = await mouseAt(tester, tester.getCenter(_item(1)));
      await mouse.moveTo(tester.getCenter(_remove(1)));
      await tester.pump();
      expect(_remove(1).hitTestable(), findsOneWidget);
      expect(_remove(0), findsNothing, reason: 'not the row under the tab');

      await mouse.down(tester.getCenter(_remove(1)));
      await mouse.up();
      await tester.pump();
      expect(document.text, '- [ ] a\n');
    },
  );

  rowsTest(
    'a line goes round the row under the pointer and its tab as one shape',
    '- [ ] a\n- [ ] $_fullLine\n',
    (tester, document) async {
      final theme = Theme.of(tester.element(_item(0)));
      final rule = tintedBand(
        theme,
        sectionHueColour(SectionHue.grey, theme.brightness),
      );
      // The line in the band of a grey section, which the signs are not drawn
      // in, as near as a paint's single floats keep it; holding [inside] and
      // none of [outside].
      PaintPattern ringed({
        List<Offset> inside = const [],
        List<Offset> outside = const [],
      }) => paints
        ..something((method, arguments) {
          if (method != #drawPath) return false;
          final [path as Path, paint as Paint] = arguments;
          return paint.style == PaintingStyle.stroke &&
              [
                (paint.color.r, rule.r),
                (paint.color.g, rule.g),
                (paint.color.b, rule.b),
                (paint.color.a, rule.a),
              ].every((pair) => (pair.$1 - pair.$2).abs() < 1e-6) &&
              inside.every(path.contains) &&
              !outside.any(path.contains);
        });
      RenderBox rows() => tester.renderObject<RenderBox>(
        find
            .ancestor(
              of: _item(0),
              matching: find.byWidgetPredicate(
                (widget) => widget is TodoTabbed,
              ),
            )
            .first,
      );
      expect(rows(), isNot(ringed()), reason: 'no row under the pointer');

      await mouseAt(tester, tester.getCenter(_item(1)));
      final box = rows();
      Offset at(Offset global) => box.globalToLocal(global);
      final tab = tester.getRect(_grip(1));
      final words = tester.getRect(_item(0));
      expect(
        box,
        ringed(
          inside: [
            at(tab.center),
            at(tester.getCenter(_item(1))),
            // Where the tab meets its row: no line between them.
            at(Offset(tab.center.dx, tab.bottom + 1)),
          ],
          // The words of the row above, left of the tab, stay outside.
          outside: [at(Offset(words.left + 4, tab.center.dy))],
        ),
      );
    },
  );

  /// The pointer at the start of the first line of the row at 1, whose tab
  /// stands over the row at 0, and a point on the straight way from there
  /// to the grip that is over the row at 0 and not yet on the tab.
  Future<(TestGesture, Offset)> onTheWay(WidgetTester tester) async {
    final row = tester.getRect(find.byKey(const ValueKey('todo-row-1')));
    final start = Offset(row.left + 20, row.top + 6);
    final mouse = await mouseAt(tester, start);
    final grip = tester.getCenter(_grip(1));
    final tab = tester.getRect(_grip(1));
    final y = row.top - 2;
    final way =
        start + (grip - start) * ((start.dy - y) / (start.dy - grip.dy));
    expect(tab.contains(way), isFalse, reason: 'not on the tab yet');
    expect(
      tester.getRect(find.byKey(const ValueKey('todo-row-0'))).contains(way),
      isTrue,
      reason: 'over the row above',
    );
    return (mouse, way);
  }

  rowsTest(
    'the tab stays with its row while the pointer heads for it over the row '
        'above',
    '- [ ] a\n- [ ] $_fullLine\n',
    (tester, document) async {
      final (mouse, way) = await onTheWay(tester);
      expect(_grip(1), findsOneWidget);
      await mouse.moveTo(way);
      await tester.pump();
      expect(_grip(1), findsOneWidget, reason: 'on its way to the tab');
      expect(_grip(0), findsNothing);

      await mouse.moveTo(tester.getCenter(_grip(1)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_grip(1), findsOneWidget, reason: 'on the tab');
      expect(_grip(0), findsNothing);
    },
  );

  rowsTest(
    'the tab stays with its row while the pointer goes up first and then '
        'right to it',
    '- [ ] a\n- [ ] $_fullLine\n',
    (tester, document) async {
      final row = tester.getRect(find.byKey(const ValueKey('todo-row-1')));
      final above = tester.getRect(find.byKey(const ValueKey('todo-row-0')));
      final mouse = await mouseAt(tester, Offset(row.left + 20, row.top + 6));
      final tab = tester.getRect(_grip(1));
      // Up over the row above, at the height of the tab's middle and then
      // the height of the row's words, then right along it.
      for (final point in [
        Offset(row.left + 22, row.top - 4),
        Offset(row.left + 24, tab.center.dy),
        for (var x = row.left + 40; x < tab.left; x += 30)
          Offset(x, tab.center.dy - 1),
      ]) {
        expect(above.contains(point), isTrue);
        await mouse.moveTo(point);
        await tester.pump(const Duration(milliseconds: 50));
        expect(_grip(1), findsOneWidget, reason: 'on its way, at $point');
        expect(_grip(0), findsNothing);
      }
      await mouse.moveTo(tester.getCenter(_grip(1)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_grip(1), findsOneWidget, reason: 'on the tab');
    },
  );

  rowsTest(
    'the tab stays with its row while the pointer goes back from it to the '
        'row over the row above',
    '- [ ] a\n- [ ] $_fullLine\n',
    (tester, document) async {
      final row = tester.getRect(find.byKey(const ValueKey('todo-row-1')));
      final above = tester.getRect(find.byKey(const ValueKey('todo-row-0')));
      final (mouse, way) = await onTheWay(tester);
      await mouse.moveTo(way);
      await tester.pump();
      final tab = tester.getRect(_grip(1));
      await mouse.moveTo(tab.center);
      await tester.pump(const Duration(milliseconds: 400));
      expect(_grip(1), findsOneWidget, reason: 'on the tab');

      // Left along the row above at the tab's height, then down to the row.
      for (final point in [
        for (var x = tab.left - 10; x > row.left + 30; x -= 40)
          Offset(x, tab.center.dy),
        Offset(row.left + 30, row.top - 2),
      ]) {
        expect(above.contains(point), isTrue);
        await mouse.moveTo(point);
        await tester.pump(const Duration(milliseconds: 50));
        expect(_grip(1), findsOneWidget, reason: 'on its way back, at $point');
        expect(_grip(0), findsNothing);
      }
      await mouse.moveTo(Offset(row.left + 30, row.top + 6));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_grip(1), findsOneWidget, reason: 'back on its row');

      // From the tab up, away from its row: the row above takes it.
      await mouse.moveTo(tab.center);
      await tester.pump();
      await mouse.moveTo(Offset(tab.left - 10, above.top + 1));
      await tester.pump();
      expect(_grip(0), findsOneWidget, reason: 'away from its row');
    },
  );

  rowsTest(
    'the row above takes the tab at once off the way, and after a while held '
        'on it',
    '- [ ] a\n- [ ] $_fullLine\n',
    (tester, document) async {
      final (mouse, way) = await onTheWay(tester);
      await mouse.moveTo(way);
      await tester.pump();
      expect(_grip(1), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 350));
      expect(_grip(0), findsOneWidget, reason: 'held still on the way');
      expect(_grip(1), findsNothing);

      await mouse.moveTo(tester.getCenter(_item(1)));
      await tester.pump();
      expect(_grip(1), findsOneWidget);
      final words = tester.getRect(_item(0));
      await mouse.moveTo(Offset(words.left + 2, words.top + 2));
      await tester.pump();
      expect(_grip(0), findsOneWidget, reason: 'off the way');
      expect(_grip(1), findsNothing);
    },
  );

  /// The grip of the task at [from], carried by a mouse of its own to [to]
  /// and, but for [hold], put down there, the mouse gone; held, the mouse
  /// comes back still down.
  /// How far over the pointer the middle of what is carried hangs, by
  /// which it aims: [over] and [onHeading] put that middle where they say.
  var lift = 0.0;

  Future<TestGesture> carry(
    WidgetTester tester,
    int from,
    Offset Function() to, {
    bool hold = false,
  }) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(_item(from)));
    if (hold) addTearDown(mouse.removePointer);
    await tester.pump();
    final grip = tester.getCenter(_grip(from));
    // What is carried aims by the middle of its first line, under its tab.
    lift = tester.getCenter(_box(from)).dy - grip.dy;
    await mouse.moveTo(grip);
    await tester.pump();
    await mouse.down(grip);
    await tester.pump();
    await mouse.moveBy(const Offset(0, 20));
    await tester.pump();
    await mouse.moveTo(to());
    await tester.pump();
    if (hold) return mouse;
    await mouse.up();
    await tester.pump();
    await mouse.removePointer();
    await tester.pump();
    return mouse;
  }

  /// Over the left of the row of the task at [line], in its upper half, or
  /// its lower; clear of the tab over its right end.
  Offset Function() over(WidgetTester tester, int line, {required bool low}) =>
      () {
        final row = tester.getRect(_item(line));
        return Offset(
          row.left + 4,
          (low ? row.bottom - 3 : row.top + 3) - lift,
        );
      };

  /// The owner's word of 2026-10-30, «добавь изменение порядка задач».
  rowsTest(
    'the grip on the tab carries a task after another or before it',
    '- [ ] a\n- [ ] b\n- [ ] c\n',
    (tester, document) async {
      await carry(tester, 0, over(tester, 2, low: true));
      expect(document.text, '- [ ] b\n- [ ] c\n- [ ] a\n');
      expect(await written(tester, document), '- [ ] b\n- [ ] c\n- [ ] a\n');

      await carry(tester, 2, over(tester, 0, low: false));
      expect(document.text, '- [ ] a\n- [ ] b\n- [ ] c\n');
    },
  );

  rowsTest(
    'a task with its buttons over its row carries the same way',
    '- [ ] $_fullLine\n- [ ] b\n- [ ] c\n',
    (tester, document) async {
      await carry(tester, 0, over(tester, 2, low: true));
      expect(document.text, '- [ ] b\n- [ ] c\n- [ ] $_fullLine\n');

      await carry(tester, 2, over(tester, 0, low: false));
      expect(document.text, '- [ ] $_fullLine\n- [ ] b\n- [ ] c\n');
    },
  );

  rowsTest(
    'a task carried takes its comment and the tasks nested under it along',
    '- [ ] a\n\n  note\n  - [ ] sub\n- [ ] b\n',
    (tester, document) async {
      await carry(tester, 0, over(tester, 4, low: true));
      expect(document.text, '- [ ] b\n- [ ] a\n\n  note\n  - [ ] sub\n');
    },
  );

  rowsTest(
    'a task carried goes only among the tasks of its level',
    '- [ ] a\n  - [ ] sub\n- [ ] b\n',
    (tester, document) async {
      final mouse = await carry(
        tester,
        2,
        over(tester, 1, low: true),
        hold: true,
      );
      expect(_drop, findsNothing, reason: 'not under another task');
      await mouse.moveTo(over(tester, 0, low: false)());
      await tester.pump();
      expect(_drop, findsOneWidget);
      // The task carried stands where it would go, over the one it goes
      // before, which makes room for it.
      expect(
        find.descendant(of: _drop, matching: find.text('b')),
        findsOneWidget,
      );
      expect(
        tester.getRect(_drop).bottom,
        lessThanOrEqualTo(tester.getRect(_item(0)).top),
      );
      await mouse.moveTo(over(tester, 1, low: true)());
      await tester.pump();
      await mouse.up();
      await tester.pump();
      expect(document.text, '- [ ] a\n  - [ ] sub\n- [ ] b\n');
    },
  );

  /// The owner's word of 2026-11-01, «если раздел или задачу нельзя положить
  /// в это место, то его/её копия и не должна там появляться».
  rowsTest(
    'a task carried after one with tasks nested under it stands after those',
    '- [ ] a\n  - [ ] sub\n- [ ] b\n- [ ] c\n',
    (tester, document) async {
      final mouse = await carry(
        tester,
        3,
        over(tester, 0, low: true),
        hold: true,
      );
      // Not between a and what it holds, but over a, where c would go.
      expect(_drop, findsOneWidget);
      expect(
        tester.getRect(_drop).bottom,
        lessThanOrEqualTo(tester.getRect(_item(0)).top),
      );
      await mouse.moveTo(over(tester, 1, low: true)());
      await tester.pump();
      expect(_drop, findsOneWidget);
      expect(
        tester
            .getRect(find.descendant(of: _drop, matching: find.text('c')))
            .left,
        closeTo(tester.getRect(find.text('a')).left, 1),
        reason: 'as far out as a',
      );
      await mouse.up();
      await tester.pump();
      expect(document.text, '- [ ] a\n  - [ ] sub\n- [ ] c\n- [ ] b\n');
    },
  );

  rowsTest(
    'the row carried fades from the press, and the pointer is the open hand '
        'over the grip and the closed one from the press to the drop',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      MouseCursor? cursor() =>
          RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);
      double fade() => tester
          .widget<Opacity>(
            find.ancestor(of: _item(0), matching: find.byType(Opacity)).first,
          )
          .opacity;
      final mouse = await mouseAt(tester, tester.getCenter(_item(0)));
      await mouse.moveTo(tester.getCenter(_grip(0)));
      await tester.pump();
      expect(cursor(), SystemMouseCursors.grab);

      await mouse.down(tester.getCenter(_grip(0)));
      await tester.pump();
      expect(cursor(), SystemMouseCursors.grabbing, reason: 'pressed');
      // The grip is the only one to want the press: it takes the task at
      // once.
      expect(fade(), lessThan(1));

      await mouse.moveBy(const Offset(0, 20));
      await tester.pump();
      await mouse.moveTo(over(tester, 1, low: true)());
      await tester.pump();
      expect(cursor(), SystemMouseCursors.grabbing, reason: 'carried');
      expect(fade(), lessThan(1));

      await mouse.up();
      await tester.pump();
      await tester.pump();
      expect(document.text, '- [ ] b\n- [ ] a\n');
      expect(fade(), 1);
    },
  );

  rowsTest(
    'the grip puts the words of the open field in the file first',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 0);
      await tester.enterText(_edit, 'a2');
      await tester.pump();
      await carry(tester, 1, over(tester, 0, low: false));
      expect(document.text, '- [ ] b\n- [ ] a2\n');
    },
  );

  /// ⌥ and [key]; returns whether a widget took it.
  Future<bool> option(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    final taken = await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pump();
    await tester.pump();
    return taken;
  }

  rowsTest(
    '⌥↓ and ⌥↑ in the words move the task among those of its level, the '
        'field open with what it holds',
    '- [ ] a\n  - [ ] sub\n- [ ] b\n',
    (tester, document) async {
      await editAt(tester, 0);
      await tester.enterText(_edit, 'a2');
      await tester.pump();

      expect(await option(tester, LogicalKeyboardKey.arrowDown), isTrue);
      expect(document.text, '- [ ] b\n- [ ] a\n  - [ ] sub\n');
      expect(fieldFocused(tester), isTrue);
      expect(wordsTyped(tester).text, 'a2');

      expect(await option(tester, LogicalKeyboardKey.arrowDown), isTrue);
      expect(document.text, '- [ ] b\n- [ ] a\n  - [ ] sub\n', reason: 'last');
      expect(fieldFocused(tester), isTrue);

      expect(await option(tester, LogicalKeyboardKey.arrowUp), isTrue);
      expect(document.text, '- [ ] a\n  - [ ] sub\n- [ ] b\n');
      expect(fieldFocused(tester), isTrue);

      await enter(tester);
      expect(document.text, '- [ ] a2\n  - [ ] sub\n- [ ] b\n');
    },
  );

  rowsTest(
    '⌥↑ in the comment moves the task before the one above, the comment '
        'open with what it holds',
    '- [ ] a\n- [ ] b\n\n  note\n',
    (tester, document) async {
      await noteAt(tester, 1);
      await tester.enterText(_noteEdit, 'note two');
      await tester.pump();

      expect(await option(tester, LogicalKeyboardKey.arrowUp), isTrue);
      expect(document.text, '- [ ] b\n\n  note\n- [ ] a\n');
      expect(noteFocused(tester), isTrue);
      expect(noteTyped(tester).text, 'note two');

      await enter(tester);
      expect(document.text, '- [ ] b\n\n  note two\n- [ ] a\n');
    },
  );

  /// The owner's word of 2026-10-30, «при переносе всё моргает красным»: a
  /// tooltip finds its place while the frame is laid out, which a tab put
  /// over its row at paint could not tell it, and Flutter painted the frame
  /// red for it.
  rowsTest(
    'the signs on the tab show their tooltips over it',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      final mouse = await mouseAt(tester, tester.getCenter(_item(1)));
      for (final (sign, tip) in [
        (_grip(1), 'Drag to move the task, or ⌥↑ ⌥↓ while editing it'),
        (_comment(1), 'Comment on the task'),
        (_remove(1), 'Remove the task'),
      ]) {
        await mouse.moveTo(tester.getCenter(sign));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text(tip), findsOneWidget);
        final over = tester.getRect(sign);
        final shown = tester.getRect(find.text(tip));
        expect(
          shown.top > over.bottom || shown.bottom < over.top,
          isTrue,
          reason: 'by its sign: $shown, $over',
        );
        expect((shown.center.dy - over.center.dy).abs(), lessThan(60));
      }
    },
  );

  /// The owner's words of 2026-10-30, «нужна отмена действий» and «я вижу,
  /// что это будут отдельные кнопки, например, в верхнем левом углу».
  rowsTest(
    'undo and redo at the top left take a removal back and make it again',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      final undo = find.byKey(const ValueKey('todo-undo'));
      final redo = find.byKey(const ValueKey('todo-redo'));
      final first = tester.getRect(_item(0));
      expect(tester.getRect(undo).bottom, lessThanOrEqualTo(first.top + 1));
      expect(tester.getRect(undo).left - first.left, lessThan(8));
      expect(
        tester.getRect(redo).left,
        greaterThanOrEqualTo(tester.getRect(undo).right),
      );
      expect(document.canUndo, isFalse);

      final mouse = await mouseAt(tester, tester.getCenter(_item(1)));
      await mouse.moveTo(tester.getCenter(_remove(1)));
      await tester.pump();
      await tester.tap(_remove(1));
      await tester.pump();
      expect(document.text, '- [ ] a\n');

      await mouse.moveTo(tester.getCenter(undo));
      await tester.pump();
      await tester.tap(undo);
      await tester.pump();
      expect(document.text, '- [ ] a\n- [ ] b\n');
      expect(await written(tester, document), '- [ ] a\n- [ ] b\n');

      await tester.tap(redo);
      await tester.pump();
      expect(document.text, '- [ ] a\n');
      expect(document.canRedo, isFalse);
    },
  );

  rowsTest(
    'undo takes back the words typed in the open field as the last change',
    '- [ ] a\n',
    (tester, document) async {
      await editAt(tester, 0);
      await tester.enterText(_edit, 'a2');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('todo-undo')));
      await tester.pump();
      await tester.pump();
      expect(document.text, '- [ ] a\n');
      expect(document.canRedo, isTrue);
    },
  );

  rowsTest(
    'the bubble on the tab opens the comment of its own task',
    '- [ ] a\n\n  one\n- [ ] b\n',
    (tester, document) async {
      final mouse = await mouseAt(tester, tester.getCenter(_item(3)));
      await mouse.moveTo(tester.getCenter(_comment(3)));
      await tester.pump();
      await mouse.down(tester.getCenter(_comment(3)));
      await mouse.up();
      await tester.pump();
      await tester.pump();
      expect(noteFocused(tester), isTrue);
      expect(noteTyped(tester).text, '');
      expect(document.text, '- [ ] a\n\n  one\n- [ ] b\n');
    },
  );

  rowsTest(
    'a double click on the × of the last open task leaves «Done» as it is',
    '- [ ] a\n- [x] d\n',
    (tester, document) async {
      window.setTodoDoneOpen(true);
      await tester.pump();
      final mouse = await mouseAt(tester, tester.getCenter(_item(0)));

      await doubleClick(tester, mouse, tester.getCenter(_remove(0)));

      expect(document.text, '- [x] d\n');
      expect(window.layout.todoDoneOpen, isTrue);
    },
  );

  /// «сейчас в ToDo новая задача уходит к последнему разделу. потом её
  /// приходится перемещать», and «последней перед первым разделом» (the
  /// owner, 2026-11-10).
  rowsTest(
    '«New task» stands over the rows, and its task goes last before the '
        'first section; «New section» under the open tasks, over «Done»',
    '- [x] d\n- [ ] a\n\n## B\n- [ ] b\n',
    (tester, document) async {
      final field = find.byKey(const Key('todo-new'));
      final section = find.byKey(const Key('todo-new-section'));
      final done = find.byKey(const Key('todo-done'));
      expect(
        tester.getBottomLeft(field).dy,
        lessThanOrEqualTo(tester.getTopLeft(_item(1)).dy),
      );
      expect(
        tester.getTopLeft(_item(4)).dy,
        lessThan(tester.getTopLeft(section).dy),
      );
      expect(
        tester.getBottomLeft(section).dy,
        lessThanOrEqualTo(tester.getTopLeft(done).dy),
      );

      window.setTodoDoneOpen(true);
      await tester.pump();
      expect(
        tester.getBottomLeft(field).dy,
        lessThanOrEqualTo(tester.getTopLeft(_item(1)).dy),
      );
      expect(
        tester.getTopLeft(_item(0)).dy,
        greaterThan(tester.getTopLeft(done).dy),
      );

      await tester.tap(field);
      await tester.pump();
      await tester.enterText(field, 'c');
      await enter(tester);
      await tester.pump();
      expect(document.text, '- [x] d\n- [ ] a\n- c\n\n## B\n- [ ] b\n');
    },
  );

  /// «когда я начинаю писать новую задачу, сразу должна пропадать надпись
  /// "Задач нет" и пункт сразу перемещаться вниз на своё место. и таком
  /// режиме оставаться, пока я не выйду из редактирования задачи (сохраню
  /// или отменю)» (the owner, 2026-11-12).
  rowsTest(
    'a new task typed stands where it will go until it is added or dropped',
    '- [ ] a\n\n## B\n- [ ] b\n',
    (tester, document) async {
      final field = find.byKey(const Key('todo-new'));
      final heading = find.byKey(const Key('todo-heading-2'));
      void onTop() => expect(
        tester.getBottomLeft(field).dy,
        lessThanOrEqualTo(tester.getTopLeft(_item(0)).dy),
      );
      void inPlace() {
        expect(
          tester.getTopLeft(field).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(_item(0)).dy),
        );
        expect(
          tester.getBottomLeft(field).dy,
          lessThanOrEqualTo(tester.getTopLeft(heading).dy),
        );
      }

      await tester.tap(field);
      await tester.pump();
      onTop();
      final node = tester.widget<TextField>(field).focusNode!;

      await tester.enterText(field, 'c');
      await tester.pump();
      inPlace();
      expect(node.hasPrimaryFocus, isTrue, reason: 'the keys move with it');
      expect(tester.widget<TextField>(field).controller!.text, 'c');

      // Erased, still being edited: it stays there.
      await tester.enterText(field, '');
      await tester.pump();
      inPlace();

      await press(tester, LogicalKeyboardKey.escape);
      onTop();
      expect(document.text, '- [ ] a\n\n## B\n- [ ] b\n');

      await tester.tap(field);
      await tester.pump();
      await tester.enterText(field, 'c');
      await tester.pump();
      inPlace();
      await enter(tester);
      await tester.pump();
      expect(document.text, '- [ ] a\n- c\n\n## B\n- [ ] b\n');
      onTop();
      expect(
        tester.widget<TextField>(field).focusNode!.hasPrimaryFocus,
        isTrue,
        reason: 'the field keeps the keys for the next one',
      );
    },
  );

  rowsTest(
    '«No tasks» goes as a new task is typed, and comes back as it is dropped',
    '',
    (tester, document) async {
      final field = find.byKey(const Key('todo-new'));
      final none = find.text('No tasks');
      expect(none, findsOneWidget);
      await tester.tap(field);
      await tester.pump();
      await tester.enterText(field, 'c');
      await tester.pump();
      expect(none, findsNothing);
      await tester.enterText(field, '');
      await tester.pump();
      expect(none, findsNothing, reason: 'still being edited');
      await press(tester, LogicalKeyboardKey.escape);
      expect(none, findsOneWidget);
    },
  );

  rowsTest(
    'a rule in the colour of the menus stands over «Done», a gap above it',
    '- [x] d\n- [ ] a\n',
    (tester, document) async {
      final field = find.byKey(const Key('todo-new'));
      final rule = find.byKey(const Key('todo-done-rule'));
      final done = find.byKey(const Key('todo-done'));
      final divider = tester.widget<Divider>(rule);
      final theme = Theme.of(tester.element(rule));
      expect(divider.color, panelRule(theme));
      expect(divider.thickness, 1);
      expect(
        tester.getTopLeft(rule).dy - tester.getBottomLeft(field).dy,
        greaterThanOrEqualTo(4),
      );
      expect(
        tester.getBottomLeft(rule).dy,
        lessThanOrEqualTo(tester.getTopLeft(done).dy),
      );
    },
  );

  rowsTest('no rule stands without a done task', '- [ ] a\n', (
    tester,
    document,
  ) async {
    expect(find.byKey(const Key('todo-done-rule')), findsNothing);
  });

  rowsTest(
    '«New task» wears a task\'s box from its first letter, level with its line',
    '- [ ] a\n',
    (tester, document) async {
      final field = find.byKey(const Key('todo-new'));
      final box = find.byKey(const Key('todo-new-box'));
      await tester.tap(field);
      await tester.pump();
      expect(box, findsNothing);

      await tester.enterText(field, 'b');
      await tester.pump();
      expect(box, findsOneWidget);
      expect(tester.getSize(box), tester.getSize(_box(0)));
      expect(tester.getCenter(box).dx, tester.getCenter(_box(0)).dx);
      final line = tester.getRect(find.text('b').last);
      expect(tester.getCenter(box).dy, closeTo(line.center.dy, 1.5));

      await tester.enterText(field, '');
      await tester.pump();
      expect(box, findsNothing);
    },
  );

  rowsTest(
    '«New task» wraps long words onto more lines, and Enter adds them as one',
    '- [ ] a\n',
    (tester, document) async {
      final field = find.byKey(const Key('todo-new'));
      await tester.tap(field);
      await tester.pump();
      final one = tester.getSize(field).height;

      final long = List.filled(12, 'words').join(' ');
      await tester.enterText(field, long);
      await tester.pump();
      expect(tester.getSize(field).height, greaterThan(one));

      await press(tester, LogicalKeyboardKey.enter);
      expect(document.text, startsWith('- [ ] a\n- words words'));
      expect(todoItems(document.text), hasLength(2));
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    },
  );

  rowsTest(
    'Enter in «New task» with spaces alone clears them and adds nothing',
    '- [ ] a\n',
    (tester, document) async {
      final field = find.byKey(const Key('todo-new'));
      await tester.tap(field);
      await tester.pump();
      await tester.enterText(field, '   ');
      await tester.pump();

      await press(tester, LogicalKeyboardKey.enter);

      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      expect(document.text, '- [ ] a\n');
    },
  );

  rowsTest(
    'Escape in «New task» drops what is typed and leaves the keys in the rows',
    '- [ ] a\n',
    (tester, document) async {
      final field = find.byKey(const Key('todo-new'));
      await tester.tap(field);
      await tester.pump();
      await tester.enterText(field, 'half');
      await tester.pump();

      await press(tester, LogicalKeyboardKey.escape);

      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
      expect(keysInRows(), isTrue);
      expect(document.text, '- [ ] a\n');
    },
  );

  rowsTest(
    'a double click on the × of the last task leaves «New task» alone',
    '- [x] d\n- [ ] a\n',
    (tester, document) async {
      window.setTodoDoneOpen(true);
      await tester.pump();
      final mouse = await mouseAt(tester, tester.getCenter(_item(0)));

      await doubleClick(tester, mouse, tester.getCenter(_remove(0)));

      expect(document.text, '- [ ] a\n');
      final field = tester.widget<TextField>(find.byKey(const Key('todo-new')));
      expect(field.focusNode!.hasFocus, isFalse);
    },
  );

  rowsTest(
    'a second pointer down does not take the press of the first',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      final mouse = await tester.startGesture(
        tester.getCenter(_item(0)),
        kind: PointerDeviceKind.mouse,
      );
      final finger = await tester.startGesture(tester.getCenter(_item(1)));
      await mouse.up();
      await tester.pump();
      await tester.pump();

      expect(tester.widget<TextField>(_edit).controller!.text, 'a');
      await finger.cancel();
    },
  );

  rowsTest(
    'a second pointer down on a comment does not take the field of the first',
    '- [ ] a\n\n  one\n- [ ] b\n\n  two\n',
    (tester, document) async {
      final mouse = await tester.startGesture(
        tester.getCenter(_note(0)),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      final finger = await tester.startGesture(tester.getCenter(_note(3)));
      await tester.pump();
      await tester.pump();

      expect(noteTyped(tester).text, 'one');
      await mouse.up();
      await finger.cancel();
      await tester.pump();
    },
  );

  rowsTest(
    'a × whose task changed under the press takes nothing, and stays',
    '- [ ] a\n- [ ] b\n',
    (tester, document) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_item(1)));
      await tester.pump();
      await mouse.down(tester.getCenter(_remove(1)));

      const outside = '- [ ] a\n- [ ] bee\n';
      await tester.runAsync(() async => File(file).writeAsStringSync(outside));
      await settleTodoIo(tester, () => document.text == outside);
      await tester.pump();
      await mouse.up();
      await tester.pump();

      expect(document.text, outside);
      expect(_remove(1).hitTestable(), findsOneWidget, reason: 'not hidden');
    },
  );

  rowsTest(
    'an outside edit that removes the task closes the comment field',
    '- [ ] a\n- [ ] b\n\n  old\n',
    (tester, document) async {
      await noteAt(tester, 1);
      await tester.enterText(_noteEdit, 'new');

      const outside = '- [ ] a\n';
      await tester.runAsync(() async => File(file).writeAsStringSync(outside));
      await settleTodoIo(tester, () => document.text == outside);
      await tester.pump();

      expect(_noteEdit, findsNothing);
      expect(keysInRows(), isTrue);
      expect(document.text, outside);
      await enter(tester);
      expect(document.text, outside);
      expect(await written(tester, document), outside);
    },
  );

  rowsTest(
    'the rows going put the comment typed in the file',
    '- [ ] a\n\n  old\n',
    (tester, document) async {
      await noteAt(tester, 0);
      await tester.enterText(_noteEdit, 'new');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(document.text, '- [ ] a\n\n  new\n');
    },
  );

  testWidgets('a comment typed for one file goes to it when the rows show '
      'another', (tester) async {
    final other = '${root.resolveSymbolicLinksSync()}/other.md';
    File(file).writeAsStringSync('- [ ] a\n\n  old\n');
    File(other).writeAsStringSync('- [ ] a\n\n  old\n');
    await closingTodoBook(tester, () => book, () async {
      final (one, two) = (await tester.runAsync(
        () async => (book.open(file), book.open(other)),
      ))!;
      await settleTodoIo(
        tester,
        () => one.state is TodoReady && two.state is TodoReady,
      );
      Widget rows(TodoDocument document) => MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: TodoRows(document: document, window: window),
        ),
      );
      await tester.pumpWidget(rows(one));
      await noteAt(tester, 0);
      await tester.enterText(_noteEdit, 'new');

      await tester.pumpWidget(rows(two));
      await tester.pump();

      expect(_noteEdit, findsNothing);
      expect(one.text, '- [ ] a\n\n  new\n');
      expect(two.text, '- [ ] a\n\n  old\n');
      expect(keysInRows(), isTrue);
    });
  }, variant: _macOS);

  testWidgets('words typed for one file go to it when the rows show another', (
    tester,
  ) async {
    final other = '${root.resolveSymbolicLinksSync()}/other.md';
    File(file).writeAsStringSync('- [ ] a\n');
    File(other).writeAsStringSync('- [ ] z\n');
    await closingTodoBook(tester, () => book, () async {
      final (one, two) = (await tester.runAsync(
        () async => (book.open(file), book.open(other)),
      ))!;
      await settleTodoIo(
        tester,
        () => one.state is TodoReady && two.state is TodoReady,
      );
      Widget rows(TodoDocument document) => MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: TodoRows(document: document, window: window),
        ),
      );
      await tester.pumpWidget(rows(one));
      await editAt(tester, 0);
      await tester.enterText(_edit, 'aye');

      await tester.pumpWidget(rows(two));
      await tester.pump();

      expect(_edit, findsNothing);
      expect(one.text, '- [ ] aye\n');
      expect(two.text, '- [ ] z\n');
      expect(keysInRows(), isTrue);
    });
  }, variant: _macOS);

  testWidgets('the conflict bar offers both sides', (tester) async {
    File(file).writeAsStringSync('- [ ] a\n');
    await closingTodoBook(tester, () => book, () async {
      final document = (await tester.runAsync(() async => book.open(file)))!;
      await settleTodoIo(tester, () => document.state is TodoReady);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(child: TodoConflictBar(document: document)),
        ),
      );
      document.edit('- [ ] mine\n');
      await runTodoIo(tester, () async {
        File(file).writeAsStringSync('- [ ] theirs\n');
        await document.flush();
      });
      await tester.pump();
      expect(document.state, isA<TodoConflict>());
      expect(find.text('Файл изменён снаружи'), findsOneWidget);

      await tester.tap(find.text('Оставить моё'));
      expect(document.state, isA<TodoReady>());
      expect(document.text, '- [ ] mine\n');
    });
  }, variant: _macOS);

  group('sections', () {
    Finder heading(int line) => find.byKey(Key('todo-heading-$line'));
    Finder words(int line) => find.byKey(Key('todo-heading-words-$line'));
    Finder fold(int line) => find.byKey(Key('todo-fold-$line'));
    final headingEdit = find.byKey(const Key('todo-heading-edit'));
    final sectionNew = find.byKey(const Key('todo-section-new'));

    Future<void> rename(WidgetTester tester, int line, String to) async {
      await tester.tap(words(line));
      await tester.pump();
      await tester.pump();
      await tester.enterText(headingEdit, to);
      await press(tester, LogicalKeyboardKey.enter);
    }

    /// The owner's word of 2026-10-31, «сделать разделы».
    rowsTest(
      'every heading stands over the open tasks, one with none too, and '
          'folds what its section holds',
      '## A\n- [ ] a\n### A1\n- [ ] a1\n## B\n- [x] done\n## C\n- [ ] c\n',
      (tester, document) async {
        for (final line in [0, 2, 4, 6]) {
          expect(heading(line), findsOneWidget, reason: '$line');
        }
        await tester.tap(fold(0));
        await tester.pump();
        expect(_item(1), findsNothing);
        expect(_item(3), findsNothing);
        expect(heading(2), findsNothing, reason: 'under the folded one');
        expect(find.text('A (2)'), findsOneWidget);
        expect(_item(7), findsOneWidget);
        expect(window.layout.todoFolded[file], ['A']);

        await tester.tap(fold(0));
        await tester.pump();
        expect(_item(1), findsOneWidget);
        expect(heading(2), findsOneWidget);
        expect(window.layout.todoFolded, isEmpty);
      },
    );

    /// `docs/backlog.md`, To Do: «У вложенных разделов нет отступа по
    /// уровню».
    rowsTest(
      'a heading stands a step in for each section it is in, three at most, '
          'over the done tasks too',
      '# T\n- [x] t\n## A\n- [ ] a\n#### A1\n- [ ] a1\n##### A2\n'
          '###### A3\n- [x] x3\n## B\n- [ ] b\n',
      (tester, document) async {
        double left(Finder finder) => tester.getTopLeft(finder).dx;
        final root = left(fold(0));
        expect(left(fold(2)) - root, 8, reason: 'in T');
        expect(left(fold(4)) - root, 16, reason: 'a level skipped is a step');
        expect(left(fold(6)) - root, 24);
        expect(left(fold(7)) - root, 24, reason: 'three steps at most');
        expect(left(fold(9)) - root, 8, reason: 'B is in T alone');

        window.setTodoDoneOpen(true);
        await tester.pump();
        // The words of a caption, not its padding, stand in.
        Finder caption(int line) => find.descendant(
          of: find.byKey(Key('todo-done-heading-$line')),
          matching: find.byType(Text),
        );
        expect(left(caption(7)) - left(caption(0)), 24);
      },
    );

    rowsTest(
      'a press on a heading renames it, Escape leaves it, and no words take '
          'it away and leave its tasks',
      '## A\n- [ ] a\n\n## B\n- [ ] b\n',
      (tester, document) async {
        await rename(tester, 0, 'Work');
        expect(document.text, '## Work\n- [ ] a\n\n## B\n- [ ] b\n');
        expect(headingEdit, findsNothing);
        expect(keysInRows(), isTrue);

        await tester.tap(words(3));
        await tester.pump();
        await tester.pump();
        await tester.enterText(headingEdit, 'X');
        await press(tester, LogicalKeyboardKey.escape);
        expect(document.text, '## Work\n- [ ] a\n\n## B\n- [ ] b\n');

        await rename(tester, 3, ' ');
        expect(document.text, '## Work\n- [ ] a\n\n- [ ] b\n');
        expect(await written(tester, document), document.text);
      },
    );

    rowsTest(
      'a folded section stays folded under its new words',
      '## A\n- [ ] a\n',
      (tester, document) async {
        await tester.tap(fold(0));
        await tester.pump();
        await rename(tester, 0, 'Work');
        expect(document.text, '## Work\n- [ ] a\n');
        expect(window.layout.todoFolded[file], ['Work']);
        expect(_item(1), findsNothing);
      },
    );

    /// The owner's word of 2026-11-01: «сейчас нет кнопки удаления раздела.
    /// но нужен выбор: удалить только заголовок раздела или весь раздел
    /// с задачами».
    rowsTest(
      'the × of a heading asks whether the heading goes alone or its '
          'section with it',
      '## A\n- [ ] a\n## B\n- [ ] b\n',
      (tester, document) async {
        final remove = find.byKey(const Key('todo-section-remove-2'));
        final alone = find.byKey(const Key('todo-section-remove-heading-2'));
        final whole = find.byKey(const Key('todo-section-remove-all-0'));
        final mouse = await mouseAt(tester, tester.getCenter(words(2)));
        await tester.tap(remove);
        await tester.pump();
        expect(alone, findsOneWidget);
        expect(find.text('Remove the section with its tasks'), findsOneWidget);
        expect(document.text, '## A\n- [ ] a\n## B\n- [ ] b\n');

        // On its way to the menu the pointer leaves the row, and the row
        // keeps the × the menu stands by.
        await mouse.moveTo(tester.getCenter(alone));
        await tester.pump();
        expect(remove, findsOneWidget);
        await tester.tap(alone);
        await tester.pump();
        expect(document.text, '## A\n- [ ] a\n- [ ] b\n');
        expect(alone, findsNothing);

        await mouse.moveTo(tester.getCenter(words(0)));
        await tester.pump();
        await tester.tap(find.byKey(const Key('todo-section-remove-0')));
        await tester.pump();
        await tester.tap(whole);
        await tester.pump();
        expect(document.text, '');
      },
    );

    rowsTest(
      'the × of a heading with nothing under it takes it at once',
      '## A\n\n## B\n- [ ] b\n',
      (tester, document) async {
        await mouseAt(tester, tester.getCenter(words(0)));
        await tester.tap(find.byKey(const Key('todo-section-remove-0')));
        await tester.pump();
        expect(document.text, '## B\n- [ ] b\n');
        expect(find.text('Remove the heading only'), findsNothing);
      },
    );

    // «Новая задача» пишет последней перед первым разделом, под названием
    // файла, если оно есть: the folded sections it lands in open, as the
    // «+» of a section opens its own.
    for (final how in ['Enter', 'the keys leaving']) {
      rowsTest(
        'a new task by $how opens the folded sections it lands in',
        '# TODO\n- [ ] t\n## A\n- [ ] a\n## B\n- [ ] b\n',
        (tester, document) async {
          for (final line in [2, 0]) {
            await tester.tap(fold(line));
            await tester.pump();
          }
          expect(window.layout.todoFolded[file], ['A', 'TODO']);
          final field = find.byKey(const Key('todo-new'));
          await tester.tap(field);
          await tester.pump();
          await tester.enterText(field, 'c');
          if (how == 'Enter') {
            await enter(tester);
          } else {
            after.requestFocus();
            await tester.pump();
          }
          await tester.pump();

          expect(
            document.text,
            '# TODO\n- [ ] t\n- c\n## A\n- [ ] a\n## B\n- [ ] b\n',
          );
          expect(window.layout.todoFolded[file], ['A'], reason: 'A holds no c');
          expect(find.text('c'), findsOneWidget, reason: 'in sight');
          expect(find.text('a'), findsNothing, reason: 'A stays folded');
        },
      );
    }

    rowsTest(
      'a folded section goes whole with the sections under it and leaves no '
          'fold',
      '## A\n- [ ] a\n### A1\n- [ ] a1\n## B\n- [ ] b\n',
      (tester, document) async {
        await tester.tap(fold(2));
        await tester.pump();
        await tester.tap(fold(0));
        await tester.pump();
        expect(window.layout.todoFolded[file], ['A1', 'A']);
        await mouseAt(tester, tester.getCenter(words(0)));
        await tester.tap(find.byKey(const Key('todo-section-remove-0')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('todo-section-remove-all-0')));
        await tester.pump();
        expect(document.text, '## B\n- [ ] b\n');
        expect(window.layout.todoFolded[file] ?? const <String>[], isEmpty);
        await tester.pump();
        expect(_item(1), findsOneWidget, reason: 'B is shown open');
      },
    );

    rowsTest(
      'the + of a heading adds tasks last among the section own, before the '
          'one under it',
      '## A\n- [ ] a\n### A1\n- [ ] a1\n',
      (tester, document) async {
        await mouseAt(tester, tester.getCenter(words(0)));
        await tester.tap(find.byKey(const Key('todo-section-add-0')));
        await tester.pump();
        await tester.pump();
        expect(
          tester.widget<TextField>(sectionNew).focusNode!.hasFocus,
          isTrue,
        );
        await tester.enterText(sectionNew, 'new');
        await press(tester, LogicalKeyboardKey.enter);
        expect(document.text, '## A\n- [ ] a\n- new\n### A1\n- [ ] a1\n');
        expect(tester.widget<TextField>(sectionNew).controller!.text, isEmpty);
        expect(
          tester.getRect(sectionNew).top,
          greaterThan(tester.getRect(_item(2)).top),
          reason: 'under the task added',
        );

        await press(tester, LogicalKeyboardKey.escape);
        expect(sectionNew, findsNothing);
        expect(keysInRows(), isTrue);
      },
    );

    rowsTest(
      '«New section» puts a heading at the end, a level under the name of '
          'the file',
      '# TODO\n\n- [ ] a\n',
      (tester, document) async {
        final field = find.byKey(const Key('todo-new-section'));
        await tester.enterText(field, 'Work');
        await press(tester, LogicalKeyboardKey.enter);
        expect(document.text, '# TODO\n\n- [ ] a\n\n## Work\n');
        expect(find.text('Work'), findsOneWidget);
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      },
    );

    /// Over the heading at [line], in its upper half, or its lower.
    Offset Function() onHeading(
      WidgetTester tester,
      int line, {
      required bool low,
    }) => () {
      final row = tester.getRect(heading(line));
      return Offset(row.left + 30, (low ? row.bottom - 3 : row.top + 3) - lift);
    };

    rowsTest(
      'a task carried onto a heading goes first in its section',
      '- [ ] x\n## A\n- [ ] a\n## B\n',
      (tester, document) async {
        await carry(tester, 0, onHeading(tester, 3, low: true));
        expect(document.text, '## A\n- [ ] a\n## B\n\n- [ ] x\n');

        await carry(tester, 4, onHeading(tester, 0, low: true));
        expect(document.text, '## A\n\n- [ ] x\n- [ ] a\n## B\n');
      },
    );

    /// The owner's words of 2026-10-31, «задача не переносится выше раздела,
    /// если выше раздела ничего нет» and «… в позицию последней в разделе
    /// выше, если она первая в разделе».
    rowsTest(
      'a task carried over a heading goes last in what stands over it',
      '## A\n\n- [ ] a\n\n## B\n\n- [ ] x\n- [ ] y\n',
      (tester, document) async {
        await carry(tester, 6, onHeading(tester, 4, low: false));
        expect(document.text, '## A\n\n- [ ] a\n- [ ] x\n\n## B\n\n- [ ] y\n');

        await carry(tester, 2, onHeading(tester, 0, low: false));
        expect(
          document.text,
          '- [ ] a\n\n## A\n\n- [ ] x\n\n## B\n\n- [ ] y\n',
        );
        expect(await written(tester, document), document.text);
      },
    );

    /// The owner's word of 2026-10-31, «я не могу перенести задачу 2 в раздел
    /// A под задачей 1».
    rowsTest(
      'a task carried under its neighbour of the section over goes there',
      '\n\n## A\n\n- [ ] 1\n\n## B\n\n- [ ] 2\n',
      (tester, document) async {
        await carry(tester, 8, over(tester, 4, low: true));
        expect(document.text, '\n\n## A\n\n- [ ] 1\n- [ ] 2\n\n## B\n');

        await carry(tester, 5, over(tester, 4, low: false));
        expect(document.text, '\n\n## A\n\n- [ ] 2\n- [ ] 1\n\n## B\n');
        expect(await written(tester, document), document.text);
      },
    );

    rowsTest(
      'a nested task carried is not put into a section',
      '- [ ] x\n  - [ ] sub\n## A\n',
      (tester, document) async {
        final mouse = await carry(
          tester,
          1,
          () => tester.getCenter(words(2)),
          hold: true,
        );
        expect(_drop, findsNothing);
        await mouse.up();
        await tester.pump();
        expect(document.text, '- [ ] x\n  - [ ] sub\n## A\n');
      },
    );

    /// The section at [line] carried by the grip on its heading to [to].
    Future<TestGesture> carrySection(
      WidgetTester tester,
      int line,
      Offset Function() to, {
      bool hold = false,
    }) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(words(line)));
      if (hold) addTearDown(mouse.removePointer);
      await tester.pump();
      final grip = tester.getCenter(find.byKey(Key('todo-section-grip-$line')));
      lift = tester.getCenter(words(line)).dy - grip.dy;
      await mouse.moveTo(grip);
      await tester.pump();
      await mouse.down(grip);
      await tester.pump();
      await mouse.moveBy(const Offset(0, 20));
      await tester.pump();
      await mouse.moveTo(to());
      await tester.pump();
      if (hold) return mouse;
      await mouse.up();
      await tester.pump();
      await mouse.removePointer();
      await tester.pump();
      return mouse;
    }

    /// The owner's words of 2026-10-31, «я хочу перенести раздел A ниже
    /// раздела B, а значит ниже задачи 2 и туда бросить. но там
    /// не появляется зеленая полоса».
    rowsTest(
      'a section carried under the last row of the next goes after it',
      '\n\n## A\n\n- [ ] 1\n\n## B\n\n- [ ] 2\n\n',
      (tester, document) async {
        // Over B, where A already stands, no line says it would go.
        final mouse = await carrySection(
          tester,
          2,
          onHeading(tester, 6, low: false),
          hold: true,
        );
        expect(_drop, findsNothing);
        // Nor between B and its task, where A would not go: the owner's word
        // of 2026-11-01, «он становится между B и задачей 2, но если я брошу,
        // он станет под задачей 2».
        await mouse.moveTo(onHeading(tester, 6, low: true)());
        await tester.pump();
        expect(_drop, findsNothing, reason: 'under the heading of B');
        await mouse.moveTo(over(tester, 8, low: true)());
        await tester.pump();
        expect(_drop, findsOneWidget, reason: 'under the task of B');
        // The task under it is not lit with its tab: «при переносе раздела
        // зачем-то выделяются задачи, над которыми я сейчас переношу».
        expect(_grip(8), findsNothing);
        await mouse.up();
        await tester.pump();
        expect(document.text, '\n\n## B\n\n- [ ] 2\n\n## A\n\n- [ ] 1\n\n');
        expect(await written(tester, document), document.text);
      },
    );

    /// The owner's words of 2026-11-01, «если я переношу раздел между
    /// задачей 2 и "Новый раздел", то зеленую черту не вижу, и если бросаю,
    /// то ничего не происходит».
    rowsTest(
      'a section carried over the fields under the rows goes last, and stands '
          'there over them',
      '\n\n## A\n\n- [ ] 1\n\n## B\n\n- [ ] 2\n\n',
      (tester, document) async {
        final field = find.byKey(const Key('todo-new-section'));
        final mouse = await carrySection(
          tester,
          2,
          () => tester.getCenter(field) - Offset(0, lift),
          hold: true,
        );
        expect(_drop, findsOneWidget);
        expect(
          find.descendant(of: _drop, matching: find.text('A')),
          findsOneWidget,
        );
        expect(
          tester.getRect(_drop).bottom,
          lessThanOrEqualTo(tester.getRect(field).top),
        );
        await mouse.up();
        await tester.pump();
        expect(document.text, '\n\n## B\n\n- [ ] 2\n\n## A\n\n- [ ] 1\n\n');
      },
    );

    rowsTest(
      'a task carried over the fields under the rows goes last',
      '- [ ] a\n- [ ] b\n',
      (tester, document) async {
        await carry(
          tester,
          0,
          () =>
              tester.getCenter(find.byKey(const Key('todo-new-section'))) -
              Offset(0, lift),
        );
        expect(document.text, '- [ ] b\n- [ ] a\n');
      },
    );

    rowsTest(
      'a section carried by its grip moves whole after another or before it',
      '## A\n- [ ] a\n## B\n- [ ] b\n## C\n- [ ] c\n',
      (tester, document) async {
        // Anywhere over the heading of C, with its task shown under it, A
        // goes before C, and the copy stands there; after C from its last
        // row.
        await carrySection(tester, 0, onHeading(tester, 4, low: true));
        expect(document.text, '## B\n- [ ] b\n## A\n- [ ] a\n## C\n- [ ] c\n');
        await carrySection(tester, 2, over(tester, 5, low: true));
        expect(document.text, '## B\n- [ ] b\n## C\n- [ ] c\n## A\n- [ ] a\n');

        await carrySection(tester, 4, onHeading(tester, 0, low: false));
        expect(document.text, '## A\n- [ ] a\n## B\n- [ ] b\n## C\n- [ ] c\n');
        expect(await written(tester, document), document.text);
      },
    );
  });

  /// A field of one view of the file writes as a press goes down in another,
  /// and moves the lines under it: the press is still the task it went down
  /// on, neither lost nor handed to a neighbour of the same words.
  for (final (pressed, which) in [(3, 'the first b'), (5, 'the second b')]) {
    testWidgets('a comment written in one view leaves the press in another '
        'on $which', (tester) async {
      File(file)
          .writeAsStringSync('- [ ] a\n\n  old\n- [ ] b\n- [ ] c\n- [ ] b\n');
      await closingTodoBook(tester, () => book, () async {
        final document = (await tester.runAsync(() async => book.open(file)))!;
        await settleTodoIo(tester, () => document.state is TodoReady);
        Widget view(String name) => SizedBox(
          key: ValueKey(name),
          width: 300,
          child: TodoRows(document: document, window: window),
        );
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(child: Column(children: [view('one'), view('two')])),
          ),
        );
        Finder inView(String name, Finder finder) =>
            find.descendant(of: find.byKey(ValueKey(name)), matching: finder);
        final note = inView('one', _note(0));
        await tester.tapAt(tester.getBottomRight(note) - const Offset(1, 1));
        await tester.pump();
        await tester.pump();
        await tester.enterText(inView('one', _noteEdit), 'old\nmore');

        await tester.tap(inView('two', _box(pressed)));
        await tester.pump();

        final items = todoItems(document.text);
        expect(items.map((item) => item.note), [
          'old\nmore',
          '',
          '',
          '',
        ], reason: 'the comment was written');
        expect(
          [for (final item in items) (item.text, item.done)],
          [
            ('a', false),
            ('b', pressed == 3),
            ('c', false),
            ('b', pressed == 5),
          ],
        );
      });
    }, variant: _macOS);
  }
}
