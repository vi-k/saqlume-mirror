import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/rendering.dart' show OffsetLayer, RenderEditable;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_find_bar.dart';
import 'package:saqlume/markdown/md_grid_selection.dart';
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/markdown/md_inline.dart' show MdRange;
import 'package:saqlume/window/edit_menu.dart';

import '../support/action_log_heard.dart';
import 'md_grid_helpers.dart';

void main() {
  final links = ConsoleLinks(
    opener: _Opener(),
    home: '/tmp',
    hostNames: const {},
    note: (_) {},
    beep: () {},
  );
  final grid = find.byType(MdGridView);
  final bar = find.byType(MdFindBar);
  final field = find.byKey(const ValueKey('markdown-find-field'));

  Future<void> show(
    WidgetTester tester,
    String text, {
    bool findable = true,
    bool findsUp = false,
    MdLook look = MdLook.text,
    bool followEnd = false,
    List<MdFrame> frames = const [],
    Rect? covered,
    double width = 600,
  }) async {
    tester.view
      ..physicalSize = Size(width, 200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: MdGridView(
            text: text,
            look: look,
            links: links,
            findable: findable,
            findsUp: findsUp,
            followEnd: followEnd,
            frames: frames,
            covered: covered,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> chord(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool shift = false,
  }) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
  }

  String count(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('markdown-find-count')))
      .data!;

  RenderMdGrid render(WidgetTester tester) => mdGridUnder(tester, grid);

  final text = [
    for (var i = 0; i < 100; i++) i % 30 == 7 ? 'the **needle** $i' : 'hay $i',
  ].join('\n\n');

  testWidgets('⌘F opens the bar, the words find and are counted', (
    tester,
  ) async {
    await show(tester, text);
    expect(bar, findsNothing);
    await chord(tester, LogicalKeyboardKey.keyF);
    expect(bar, findsOneWidget);
    await tester.enterText(field, 'NEEDLE');
    await tester.pump();
    await tester.pump();
    expect(count(tester), '1 of 4');
    final found = render(tester).found;
    expect(
      [for (final f in found) text.substring(f.start, f.end)],
      ['needle', 'needle', 'needle', 'needle'],
    );
    await tester.enterText(field, 'nothing like it');
    await tester.pump();
    expect(count(tester), 'Not found');
  });

  /// Whether the four cells from [range]'s start hold a pixel of [colour].
  Future<bool> drawsIn(WidgetTester tester, MdRange range, Color colour) async {
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    final bounds = Offset.zero & tester.view.physicalSize;
    final pixels = (await tester.runAsync(() async {
      final image = await layer.toImage(bounds);
      final data = await image.toByteData();
      image.dispose();
      return data;
    }))!;
    final view = render(tester);
    final origin = view.localToGlobal(Offset.zero);
    final place = view.mdLayout!.placeOf(range.start)!;
    final column = view.mdLayout!.line(place.line).columns[place.unit];
    final cell = view.cellSize;
    final left = origin.dx + RenderMdGrid.inset + column * cell.width;
    final top = origin.dy + place.line * cell.height;
    for (var y = top; y < top + cell.height; y++) {
      for (var x = left; x < left + 4 * cell.width; x++) {
        final at = (y.toInt() * bounds.width.toInt() + x.toInt()) * 4;
        if (pixels.getUint32(at) >> 8 == colour.toARGB32() & 0xFFFFFF) {
          return true;
        }
      }
    }
    return false;
  }

  // Code's red on the shown match's ground of the dark is 1.1 to 1, and its
  // yellow on the light's 1.3: the judge of the owner's task 28.
  testWidgets('the words of the match shown are black, as the console\'s, '
      'the others in their own colour', (tester) async {
    await show(tester, "```dart\nf('aaaa');\nf('aaaa');\n```");
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.enterText(field, 'aaaa');
    await tester.pump();
    await tester.pump();
    expect(count(tester), '1 of 2');
    final red = consoleTheme(Brightness.light).red;
    final view = render(tester);
    Future<bool> holds(MdRange range, Color colour) =>
        drawsIn(tester, range, colour);
    final [first, second] = view.found;
    expect(view.foundShown, first);
    expect(await holds(first, red), isFalse);
    expect(await holds(first, const Color(0xFF000000)), isTrue);
    expect(await holds(second, red), isTrue);
  });

  // ⌘F takes a selected word, and the match shown is the selection then:
  // black on its blue would not read (codex's review of task 28, round 1).
  testWidgets('the match shown under the selection keeps its own colour', (
    tester,
  ) async {
    const code = "```dart\nf('aaaa');\nf('aaaa');\n```";
    await show(tester, code);
    final start = code.indexOf('aaaa');
    tester
        .state<MdGridViewState>(grid)
        .debugSelect(MdSelection(start, start + 4));
    await tester.pump();
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.pump();
    expect(count(tester), '1 of 2');
    final shown = render(tester).foundShown!;
    expect(shown.start, start);
    final red = consoleTheme(Brightness.light).red;
    expect(await drawsIn(tester, shown, red), isTrue);
    expect(await drawsIn(tester, shown, const Color(0xFF000000)), isFalse);
  });

  // «поиска в беседе и задачах веди снизу вверх. т.е. 1-я найденная в самом
  // низу» (the owner, 2026-11-30).
  testWidgets('a view that finds up starts at the bottom and goes up', (
    tester,
  ) async {
    await show(tester, text, findsUp: true, followEnd: true);
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.enterText(field, 'needle');
    await tester.pump();
    await tester.pump();
    String shown() {
      final range = render(tester).foundShown!;
      return text.substring(range.start, text.indexOf('\n', range.start));
    }

    expect(count(tester), '1 of 4');
    expect(shown(), 'needle** 97');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(count(tester), '2 of 4');
    expect(shown(), 'needle** 67');
    // ⌘G goes on up; ↑ is the next match, ↓ the one before.
    await chord(tester, LogicalKeyboardKey.keyG);
    expect(count(tester), '3 of 4');
    expect(shown(), 'needle** 37');
    await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
    await tester.pump();
    expect(count(tester), '4 of 4');
    expect(shown(), 'needle** 7');
    await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
    await tester.pump();
    expect(count(tester), '1 of 4', reason: 'round past the top');
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
    await tester.pump();
    expect(count(tester), '4 of 4', reason: 'round past the bottom');
    // ⇧⌘G goes down, from the top one to the one under it.
    await chord(tester, LogicalKeyboardKey.keyG, shift: true);
    expect(count(tester), '3 of 4');
    expect(shown(), 'needle** 37');
  });

  // The words looked for stand in the field the tree's filter has: the
  // owner on 2026-11-30, «сделай поле поиска в беседе и файлах таким же,
  // как в файлах».
  testWidgets('the words looked for stand in a search field of the Mac', (
    tester,
  ) async {
    await show(tester, text);
    await chord(tester, LogicalKeyboardKey.keyF);
    final frame = find.byKey(const ValueKey('markdown-find-frame'));
    expect(tester.getSize(frame).height, 22);
    expect(
      find.descendant(of: frame, matching: find.byIcon(Icons.search)),
      findsOneWidget,
    );
    expect(find.descendant(of: frame, matching: field), findsOneWidget);
    expect(tester.widget<TextField>(field).cursorHeight, lessThan(22 - 6));
    // The words, the hint and the caret in the frame's middle, on the Mac
    // too, where a field told to centre its text set it four points low:
    // the owner's picture of 2026-11-30, «криво».
    final box = tester.getRect(frame);
    final hint = tester.getRect(
      find.descendant(of: frame, matching: find.text('Find')),
    );
    expect(hint.center.dy, closeTo(box.center.dy, 0.5));
    final RenderEditable editable = tester
        .state<EditableTextState>(find.byType(EditableText))
        .renderEditable;
    final caret = editable.getLocalRectForCaret(const TextPosition(offset: 0));
    final top = editable.localToGlobal(caret.topLeft).dy;
    expect(top, greaterThan(box.top + 1));
    expect(top + caret.height, lessThan(box.bottom - 1));
    expect(top + caret.height / 2, closeTo(box.center.dy, 1));
    // The cross that closes the bar stands outside the field.
    expect(
      find.descendant(of: frame, matching: find.byIcon(Icons.close)),
      findsNothing,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // «сейчас беседа забирает на себя фокус. но в реальности он нужен только
  // для того, чтобы скопировать текст» (the owner, 2026-11-27): History's
  // page finds, and its keys go back to the console as the bar closes.
  testWidgets('a view that takes no keys gives them back where they were as '
      'its bar closes, the match chosen for whoever has them to copy', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(600, 200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chosen = MdGridChosen();
    addTearDown(chosen.dispose);
    final console = FocusNode(debugLabel: 'console');
    addTearDown(console.dispose);
    final view = GlobalKey<MdGridViewState>();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Column(
            children: [
              Focus(
                focusNode: console,
                autofocus: true,
                child: const SizedBox(height: 10),
              ),
              Expanded(
                child: MdGridView(
                  key: view,
                  text: text,
                  look: MdLook.text,
                  links: links,
                  findable: true,
                  chosen: chosen,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(console.hasPrimaryFocus, isTrue, reason: 'shown, it takes none');
    await tester.tapAt(tester.getCenter(grid));
    await tester.pump();
    expect(console.hasPrimaryFocus, isTrue, reason: 'pressed, none either');

    view.currentState!.openFind();
    await tester.pump();
    expect(console.hasPrimaryFocus, isFalse, reason: 'the bar has them');
    await tester.enterText(field, 'needle');
    await tester.pump();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(bar, findsNothing);
    expect(console.hasPrimaryFocus, isTrue, reason: 'back where they were');
    expect(chosen.isChosen, isTrue, reason: 'the match shown stays chosen');
  });

  testWidgets('the arrows move in the words looked for: the menu over the '
      'view does not take them', (tester) async {
    // The owner on 2026-11-30: «в фильтре не работают стрелки. также как и
    // в поиске в беседе».
    await show(tester, text);
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.enterText(field, 'needle');
    await tester.pump();
    TextSelection at() => tester.widget<TextField>(field).controller!.selection;
    expect(at().baseOffset, 6);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(at().baseOffset, 5);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(at().baseOffset, 6);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(at().baseOffset, 0);
    expect(count(tester), '1 of 4');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Return goes on and brings the match into sight', (tester) async {
    await show(tester, text);
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.enterText(field, 'needle');
    await tester.pump();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(count(tester), '2 of 4');
    expect(mdGridDrawn(tester, grid), contains('the needle 37'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    await tester.pump();
    expect(count(tester), '1 of 4');
    await chord(tester, LogicalKeyboardKey.keyG, shift: true);
    await tester.pump();
    expect(count(tester), '4 of 4');
    expect(mdGridDrawn(tester, grid), contains('the needle 97'));
    await chord(tester, LogicalKeyboardKey.keyG);
    await tester.pump();
    expect(count(tester), '1 of 4');
    expect(mdGridDrawn(tester, grid), contains('the needle 7'));
  });

  testWidgets("the bar's keys are a line each in the journal, as its arrows "
      'are, and an arrow pressed is one line', (tester) async {
    await show(tester, text);
    final said = actionsHeard();
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.enterText(field, 'needle');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await chord(tester, LogicalKeyboardKey.keyG);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(bar, findsNothing);
    // The page's own ⌘G, the bar closed, opens it again.
    await chord(tester, LogicalKeyboardKey.keyG);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
    await tester.pump();
    expect(count(tester), '4 of 4');
    expect(
      [for (final line in said) (line['event'], line['by'], line['what'])],
      [
        ('search_toggle', 'key', null),
        ('edit_command', 'key', 'find_next'),
        ('edit_command', 'key', 'find_previous'),
        ('edit_command', 'key', 'find_next'),
        ('search_toggle', 'key', null),
        ('edit_command', 'key', 'find_next'),
        ('edit_command', null, 'find_next'),
      ],
    );
    expect(
      [for (final line in said) line['on']],
      [
        true, null, null, null, false, null, null, //
      ],
    );
  });

  testWidgets('Esc closes the bar and the match shown stays selected', (
    tester,
  ) async {
    await show(tester, text);
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.enterText(field, 'needle');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(bar, findsNothing);
    expect(render(tester).found, isEmpty);
    final selection = render(tester).selection!;
    expect(text.substring(selection.start, selection.end), 'needle');
    // ⌘G opens it again on the same words, past the selection.
    await chord(tester, LogicalKeyboardKey.keyG);
    await tester.pump();
    expect(bar, findsOneWidget);
    expect(count(tester), '2 of 4');
  });

  testWidgets('⌘F takes a selection on one line', (tester) async {
    await show(tester, text);
    final state = tester.state<MdGridViewState>(grid);
    final start = text.indexOf('hay 3');
    // A selection made as a double click makes it: the word «hay».
    state.debugSelect(MdSelection(start, start + 3));
    await tester.pump();
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, 'hay');
    expect(count(tester), '4 of 96');
  });

  testWidgets('a match above the lines counted is reached', (tester) async {
    final long = [
      'the needle at the top',
      for (var i = 0; i < 3000; i++) 'hay $i',
    ].join('\n\n');
    // A conversation's entries, each in its frame: counted from the end.
    final frames = [
      const MdFrame(start: 0, mark: '⏺'),
      for (
        var at = long.indexOf('\n\nhay');
        at >= 0;
        at = long.indexOf('\n\nhay', at + 1)
      )
        MdFrame(start: at + 2, mark: '⏺'),
    ];
    await show(tester, long, followEnd: true, frames: frames);
    await tester.pump();
    expect(render(tester).mdLayout!.complete, isFalse);
    expect(mdGridDrawn(tester, grid), contains(contains('hay 2999')));
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.enterText(field, 'needle');
    await tester.pump();
    await tester.pump();
    expect(count(tester), '1 of 1');
    expect(
      mdGridDrawn(tester, grid),
      contains(contains('the needle at the top')),
    );
  });

  // The second review of task 636: a page that keeps its end took the match
  // shown up past its top as the lines under it wrapped into more.
  testWidgets('a match shown stays in sight as a page at its end narrows', (
    tester,
  ) async {
    final long = [
      for (var i = 0; i < 40; i++) 'hay $i',
      'the needle',
      'word ' * 60,
    ].join('\n\n');
    double down() {
      final shown = render(tester);
      final line = shown.mdLayout!.lineNear(long.indexOf('needle'));
      return line * shown.cellSize.height - shown.viewTop;
    }

    await show(tester, long, followEnd: true);
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.pump();
    final state = tester.state<MdGridViewState>(grid)..toEnd();
    await tester.pump();
    await tester.enterText(field, 'needle');
    await tester.pump();
    await tester.pump();
    expect(count(tester), '1 of 1');
    expect(state.atEnd, isTrue);
    final cell = render(tester).cellSize.height;
    expect(down(), inInclusiveRange(0, render(tester).size.height - cell));

    await show(tester, long, followEnd: true, width: 330);
    expect(count(tester), '1 of 1');
    expect(down(), inInclusiveRange(0, render(tester).size.height - cell));
  });

  // The review of task 225, round 3: what covers the view came over the
  // match shown after it had been brought into sight, as the window
  // narrowed, and nothing brought it out from under.
  testWidgets('a cover that comes over the match shown brings it out', (
    tester,
  ) async {
    await show(tester, text);
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.enterText(field, 'needle');
    await tester.pump();
    await tester.pump();
    expect(count(tester), '1 of 4');
    final shown = render(tester);
    final cell = shown.cellSize.height;
    final line = shown.mdLayout!.lineNear(text.indexOf('needle'));
    final down = line * cell - shown.viewTop;
    expect(down, inInclusiveRange(0, shown.size.height - cell));
    final cover = Rect.fromLTWH(0, down, 600, cell);
    await show(tester, text, covered: cover);
    final now = line * cell - shown.viewTop;
    expect(now, greaterThanOrEqualTo(cover.bottom), reason: 'out from under');
    expect(now + cell, lessThanOrEqualTo(shown.size.height), reason: 'seen');
    expect(count(tester), '1 of 4');
  });

  // A cover that comes over the match shown moves the page in its layout,
  // which tells no scroll: the right button's menu stood over other words
  // (found past the fourth review of task 86).
  testWidgets('a cover that brings the match shown out closes a menu over '
      'the page; one over another line leaves it', (tester) async {
    await show(tester, text);
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.enterText(field, 'needle');
    await tester.pump();
    await tester.pump();
    final shown = render(tester);
    final cell = shown.cellSize.height;
    final line = shown.mdLayout!.lineNear(text.indexOf('needle'));
    final down = line * cell - shown.viewTop;
    tester.state<MdGridViewState>(grid).debugSelect(const MdSelection(0, 3));
    await tester.pump();
    await tester.tapAt(
      tester.getCenter(grid),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await tester.pump(const Duration(milliseconds: 500));
    final menu = find.text('Copy Text');
    expect(menu, findsOneWidget);
    final top = shown.viewTop;

    final away = down >= 2 * cell ? 0.0 : down + 2 * cell;
    await show(tester, text, covered: Rect.fromLTWH(0, away, 600, cell));
    await tester.pump();
    expect(shown.viewTop, top);
    expect(menu, findsOneWidget, reason: 'over another line');

    await show(tester, text, covered: Rect.fromLTWH(0, down, 600, cell));
    await tester.pump();
    expect(shown.viewTop, isNot(top), reason: 'out from under');
    expect(menu, findsNothing);
  });

  testWidgets('a cover that comes over no match shown, over another line, '
      'or over a match out of sight leaves the page', (tester) async {
    await show(tester, text);
    final shown = render(tester);
    final cell = shown.cellSize.height;
    await show(tester, text, covered: Rect.fromLTWH(0, 0, 600, 3 * cell));
    expect(shown.viewTop, 0, reason: 'no match shown');
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.enterText(field, 'needle');
    await tester.pump();
    await tester.pump();
    final line = shown.mdLayout!.lineNear(text.indexOf('needle'));
    final top = shown.viewTop;
    final down = line * cell - top;
    final away = down >= 2 * cell ? 0.0 : down + 2 * cell;
    await show(tester, text, covered: Rect.fromLTWH(0, away, 600, cell));
    expect(shown.viewTop, top, reason: 'over another line');
    final below = line * cell + shown.size.height;
    tester.state<MdGridViewState>(grid).scrollTo(below);
    await tester.pump();
    await tester.pump();
    expect(shown.viewTop, below);
    await show(tester, text, covered: Rect.fromLTWH(0, 0, 600, 4 * cell));
    expect(shown.viewTop, below, reason: 'the match out of sight');
    expect(count(tester), '1 of 4');
  });

  // The review of task 225: a match whose wide character's second cell
  // stood under what covers the view counted as in sight, its right edge
  // taken one cell after its column.
  testWidgets('a match whose wide character ends under what covers the '
      'view is brought out', (tester) async {
    final wide = [for (var i = 0; i < 100; i++) i == 40 ? 'hay 漢' : 'hay $i']
        .join('\n\n');
    final at = wide.indexOf('漢');
    await show(tester, wide);
    final layout = render(tester).mdLayout!;
    final place = layout.placeOf(at)!;
    final column = layout.line(place.line).columns[place.unit];
    final cell = render(tester).cellSize;
    // Its left edge through the character's second cell, over the top line.
    final cover = Rect.fromLTRB(
      render(tester).left + (column + 1.5) * cell.width,
      0,
      600,
      cell.height,
    );
    await show(tester, wide, covered: cover);
    await chord(tester, LogicalKeyboardKey.keyF);
    for (var frame = 0; frame < 3; frame++) {
      await tester.pump();
    }
    tester.state<MdGridViewState>(grid).scrollTo(place.line * cell.height);
    await tester.pump();
    await tester.pump();
    expect(
      render(tester).viewTop,
      place.line * cell.height,
      reason: 'its line at the top, the cover over it',
    );
    await tester.enterText(field, '漢');
    for (var frame = 0; frame < 3; frame++) {
      await tester.pump();
    }
    expect(count(tester), '1 of 1');
    final down = place.line * cell.height - render(tester).viewTop;
    expect(down, greaterThanOrEqualTo(cover.bottom), reason: 'out from under');
  });

  // The review of task 225: a match off the right of a line that slides
  // sideways slid in short of its wide character's second cell.
  testWidgets('a match ending in a wide character off the right of a '
      'sideways line slides in whole', (tester) async {
    final header = [
      for (var i = 0; i < 30; i++)
        if (i == 25) 'x漢' else 'c$i',
    ];
    final table =
        'para\n\n| ${header.join(' | ')} |\n'
        '|${List.filled(30, '---').join('|')}|';
    await show(tester, table);
    await chord(tester, LogicalKeyboardKey.keyF);
    await tester.enterText(field, 'x漢');
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump();
    }
    expect(count(tester), '1 of 1');
    final shown = render(tester);
    final layout = shown.mdLayout!;
    final place = layout.placeOf(table.indexOf('漢'))!;
    final line = layout.line(place.line);
    expect(layout.sideways(line.node), isTrue);
    final cell = shown.cellSize.width;
    final right = (line.columns[place.unit] + 2) * cell;
    expect(
      shown.sidewaysOf(line.node),
      greaterThan(0),
      reason: 'slid to the match',
    );
    expect(
      shown.sidewaysOf(line.node) + shown.textWidth,
      greaterThanOrEqualTo(right),
      reason: 'both cells of 漢 in sight',
    );
  });

  // The review of task 445's design: the cells of a table scrolled sideways
  // wrap, and only the first letter of a match gone over to the next line
  // was brought into sight.
  for (final (side, slid) in [('right', 0.0), ('left', 9000.0)]) {
    testWidgets('a match over two lines of a cell slides in whole from the '
        '$side', (tester) async {
      final filler = [for (var i = 0; i < 12; i++) 'column$i'].join(' | ');
      const text = 'some words before the found phrase and after it';
      String row(String filler, String text) =>
          slid == 0 ? '| $filler | $text |' : '| $text | $filler |';
      final table =
          'para\n\n${row(filler, 'text')}\n'
          '|${List.filled(13, '---').join('|')}|\n'
          '${row(filler, text)}';
      await show(tester, table);
      final layout = render(tester).mdLayout!;
      final cellAt = table.indexOf(text);
      final first = layout.placeOf(cellAt)!.line;
      final node = layout.line(first).node;
      if (slid > 0) {
        final pad = TestPointer(1, PointerDeviceKind.trackpad);
        final over = tester.getTopLeft(find.byType(MdGridView));
        final at = over + Offset(100, 4.5 * render(tester).cellSize.height);
        await tester.sendEventToBinding(pad.panZoomStart(at));
        await tester.sendEventToBinding(
          pad.panZoomUpdate(at, pan: Offset(-slid, 0)),
        );
        await tester.sendEventToBinding(pad.panZoomEnd());
        await tester.pump();
        expect(render(tester).sidewaysOf(node), greaterThan(0));
      }
      final before = render(tester).sidewaysOf(node);
      await chord(tester, LogicalKeyboardKey.keyF);
      // From the last word of the cell's first line to the first of the next.
      var cut = cellAt;
      while (table.codeUnitAt(cut + 1) == 0x20 ||
          layout.placeOf(cut + 1)?.line == first) {
        cut++;
      }
      final word = table.lastIndexOf(' ', cut - 1) + 1;
      final match = table.substring(word, table.indexOf(' ', cut + 1));
      expect(match, contains(' '), reason: 'on two lines');
      await tester.enterText(field, match);
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump();
      }
      expect(count(tester), '1 of 1');
      final shown = render(tester);
      final cell = shown.cellSize.width;
      final from = shown.sidewaysOf(node);
      expect(from, isNot(before), reason: 'slid to it');
      for (var at = word; at < word + match.length; at++) {
        final place = layout.placeOf(at);
        if (place == null) continue;
        final column = layout.line(place.line).columns[place.unit];
        expect(column * cell, greaterThanOrEqualTo(from - 0.01));
        expect(
          (column + 1) * cell,
          lessThanOrEqualTo(from + shown.textWidth + 0.01),
          reason: '«${table[at]}» of «$match»',
        );
      }
    });
  }

  // The first review of task 445: the space a cell wraps at is not drawn,
  // and a match that began or ended with it was counted but never slid to.
  for (final (kind, match) in [
    ('begins', ' found phrase'),
    ('ends', 'the found phrase '),
  ]) {
    testWidgets('a match that $kind with the space a cell wraps at is slid '
        'to', (tester) async {
      final filler = [for (var i = 0; i < 12; i++) 'column$i'].join(' | ');
      final table =
          'para\n\n| $filler | text |\n'
          '|${List.filled(13, '---').join('|')}|\n'
          '| $filler | some words before the found phrase and after it |';
      await show(tester, table);
      final layout = render(tester).mdLayout!;
      final start = table.indexOf(match);
      final space = kind == 'begins' ? start : start + match.length - 1;
      expect(layout.placeOf(space), isNull, reason: 'wrapped at');
      await chord(tester, LogicalKeyboardKey.keyF);
      await tester.enterText(field, match);
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump();
      }
      expect(count(tester), '1 of 1');
      final shown = render(tester);
      final places = layout.placesOf(start, start + match.length)!;
      final line = layout.line(places.last.line);
      final from = shown.sidewaysOf(line.node);
      expect(from, greaterThan(0));
      expect(
        (line.columns[places.last.unit] + 1) * shown.cellSize.width,
        lessThanOrEqualTo(from + shown.textWidth + 0.01),
      );
    });
  }

  // The first review of task 445: the first line of a match on the view's
  // last one counted as in sight, and its rest stayed under the edge.
  testWidgets('a match over two lines comes into sight whole', (tester) async {
    final words = [for (var i = 0; i < 400; i++) 'word$i'].join(' ');
    await show(tester, words);
    await chord(tester, LogicalKeyboardKey.keyF);
    final layout = render(tester).mdLayout!;
    final cell = render(tester).cellSize.height;
    // The words either side of the end of the line that stands last.
    const line = 20;
    final next = layout.sourceAtLine(line + 1);
    final match = words.substring(
      words.lastIndexOf(' ', next - 2) + 1,
      words.indexOf(' ', next),
    );
    final view = tester.state<MdGridViewState>(grid);
    final height = render(tester).size.height;
    view.scrollTo((line + 1) * cell - height);
    await tester.pump();
    await tester.pump();
    await tester.enterText(field, match);
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump();
    }
    expect(count(tester), '1 of 1');
    final top = render(tester).viewTop;
    expect(line * cell, greaterThanOrEqualTo(top));
    expect((line + 2) * cell, lessThanOrEqualTo(top + height + 0.01));
    // In sight whole, it moves nothing.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(render(tester).viewTop, top);
  });

  testWidgets('a view that does not find leaves ⌘F alone', (tester) async {
    await show(tester, text, findable: false);
    await chord(tester, LogicalKeyboardKey.keyF);
    expect(bar, findsNothing);
    await tester.tap(grid);
    await tester.pump();
    expect(editFromMenu('find'), isFalse);
  });

  testWidgets('«Edit → Find»\'s items do what ⌘F and ⌘G do', (tester) async {
    // «пункт "Найти" с ⌘F и ⌘G в меню "Правка"» (the owner, 2026-11-22).
    await show(tester, text);
    await tester.tap(grid);
    await tester.pump();
    expect(editFromMenu('find'), isTrue);
    await tester.pump();
    expect(bar, findsOneWidget);
    await tester.enterText(field, 'needle');
    await tester.pump();
    await tester.pump();
    expect(count(tester), '1 of 4');
    expect(editFromMenu('findNext'), isTrue);
    await tester.pump();
    await tester.pump();
    expect(count(tester), '2 of 4');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(bar, findsNothing);
    // From the page, as its ⌘G: the bar again, past the match selected.
    expect(editFromMenu('findNext'), isTrue);
    await tester.pump();
    await tester.pump();
    expect(bar, findsOneWidget);
    expect(count(tester), '3 of 4');
    expect(editFromMenu('findPrevious'), isTrue);
    await tester.pump();
    await tester.pump();
    expect(count(tester), '2 of 4');
  });
}

final class _Opener implements LinkOpener {
  @override
  Future<bool> open(Uri target) async => true;

  @override
  Future<bool> select(String path) async => true;
}
