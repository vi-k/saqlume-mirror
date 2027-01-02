import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/marks/mark_mode.dart';
import 'package:saqlume/marks/marked_picture.dart';
import 'package:saqlume/marks/marked_words.dart';
import 'package:saqlume/window/html_page_view.dart';

import '../support/mark_fixtures.dart';
import '../support/page_host_fixture.dart';

// The owner's task 647, 2027-01-02: remarks on the elements of an html page
// in its tab, over the page of the Mac; Linux's differs in who has the keys.
void main() {
  const path = '/work/a.html';
  const tab = 'job:1\n$path';
  late FakePageHost host;
  late HtmlPages pages;
  late MarkMode mode;
  late FakeMarkPlace place;
  late int dismissed;

  // What the pictures of the page hold, and the paths read for it.
  late String holds;
  late List<List<String>> read;

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          SystemChannels.platform_views,
          (call) async => null,
        );
    host = FakePageHost()..view = const Size(600, 400);
    holds = 'first';
    read = [];
    pages = HtmlPages(
      host: host,
      stamps: (paths) async {
        read.add(paths);
        return {for (final path in paths) path: holds};
      },
    )..listen(open: (_) {});
    mode = MarkMode();
    place = FakeMarkPlace();
    dismissed = 0;
  });
  tearDown(() {
    pages.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform_views, null);
  });

  final note = find.byKey(const ValueKey('mark-note'));
  final field = find.byKey(const ValueKey('mark-note-field'));
  String said(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const ValueKey('mark-note-goes'))).data!;

  Future<void> show(
    WidgetTester tester, {
    bool on = true,
    bool marks = true,
  }) async {
    tester.view
      ..physicalSize = const Size(600, 400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (on && !mode.on) mode.toggle();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HtmlPageView(
          key: const ValueKey(path),
          path: path,
          tab: tab,
          exists: (_) => false,
          onDismiss: () => dismissed++,
          pages: pages,
          mode: marks ? mode : null,
          marks: marks ? place : null,
        ),
      ),
    );
    await tester.pump();
  }

  /// What the page said is heard by now.
  Future<void> hear(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  Future<void> choose(
    WidgetTester tester, {
    String id = '1',
    Rect rect = const Rect.fromLTWH(100, 200, 80, 40),
  }) async {
    host.chosen(tab, id, rect: rect);
    await hear(tester);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await hear(tester);
  }

  MarkedPicture shotOf(
    int number, {
    String source = path,
    String? selector,
    Rect? part,
  }) => MarkedPicture(
    source: source,
    clean: '/marks/$number.png',
    width: 400,
    height: 300,
    marks: [
      PlaceMark(
        number: number,
        label: 'Frame $number',
        rect: const Rect.fromLTWH(1, 2, 3, 4),
        selector: selector,
        trace: 't$number',
        part: part,
      ),
    ],
  );

  testWidgets('the field stands by the chosen element and goes with it', (
    tester,
  ) async {
    await show(tester);
    expect(host.state, containsPair('on', true));
    await choose(tester);
    expect(said(tester), 'To the prompt · Enter adds it');
    expect(host.state!['chosen'], {
      'id': '1',
      'selector': '#save',
      'trace': null,
      'part': null,
    });
    expect(tester.getTopLeft(note), const Offset(190, 200));

    host.place(tab, '1', const Rect.fromLTWH(100, 120, 80, 40));
    await hear(tester);
    expect(tester.getTopLeft(note), const Offset(190, 120));
    // A word of another element, late, moves nothing.
    host.place(tab, '0', const Rect.fromLTWH(0, 0, 80, 40));
    await hear(tester);
    expect(tester.getTopLeft(note), const Offset(190, 120));

    // The page zoomed twice by itself: its points are two of the window's.
    host
      ..view = const Size(300, 200)
      ..place(tab, '1', const Rect.fromLTWH(50, 60, 40, 20));
    await hear(tester);
    expect(tester.getTopLeft(note), const Offset(190, 120));
  });

  testWidgets('with the mode off a word of the page opens nothing', (
    tester,
  ) async {
    await show(tester);
    mode.toggle();
    await tester.pump();
    expect(host.state, containsPair('on', false));
    await choose(tester);
    expect(note, findsNothing);
  });

  testWidgets('a page with no remarks is told nothing till the mode is on', (
    tester,
  ) async {
    await show(tester, on: false);
    host.events!.marks(tab, '{"kind":"ready"}');
    await hear(tester);
    expect(host.ran, isEmpty);
    mode.toggle();
    await tester.pump();
    expect(host.kinds, ['state']);
  });

  testWidgets('added, a picture of the place goes with what the element is, '
      'and the keys come back to the page', (tester) async {
    await show(tester);
    await choose(tester);
    host
      ..element = const Rect.fromLTWH(100, 200, 80, 40)
      ..keyed.clear();
    place.holds = Completer();
    await tester.enterText(field, ' bigger ');
    await press(tester, LogicalKeyboardKey.enter);
    expect(mode.adding, isTrue);
    // Another place is not chosen meanwhile, nor is the field closed by it.
    await choose(tester, id: '2', rect: const Rect.fromLTWH(0, 0, 20, 20));
    expect((mode.spot! as PageSpot).id, '1');
    await pumpUntilDrawn(tester, () => place.given.isNotEmpty);
    place.holds!.complete();
    await pumpUntilDrawn(tester, () => !mode.adding);
    await tester.pump();

    final remark = place.given.single;
    expect(remark.source, path);
    expect((remark.page, remark.kind), (true, 'png'));
    expect(remark.words, 'bigger');
    expect(
      (remark.selector, remark.trace, remark.element, remark.said),
      ('#save', null, 'button#save', 'Save'),
    );
    // 480 wide at the least, 160 over and under, two pixels to a point.
    final codec = await tester.runAsync(
      () => ui.instantiateImageCodec(remark.bytes),
    );
    final image = (await tester.runAsync(codec!.getNextFrame))!.image;
    expect((image.width, image.height), (960, 732));
    expect(remark.rect, const Rect.fromLTRB(194, 326, 366, 418));
    expect(note, findsNothing);
    expect(mode.on, isTrue);
    expect(host.keyed, [tab]);
  });

  testWidgets('a frame drawn goes with the part it is of, and comes back to '
      'the page by it', (tester) async {
    await show(tester);
    const part = [10.25, 20.0, 110.25, 60.0];
    host
      ..chosen(tab, '1', part: part)
      ..element = const Rect.fromLTWH(300, 200, 100, 40);
    await hear(tester);
    expect((host.state!['chosen']! as Map)['part'], part);
    await tester.enterText(field, 'bigger');
    await press(tester, LogicalKeyboardKey.enter);
    await pumpUntilDrawn(tester, () => place.given.isNotEmpty && !mode.adding);
    expect(place.given.single.part, const Rect.fromLTRB(10.25, 20, 110.25, 60));

    place.show([shotOf(1, selector: '#a', part: place.given.single.part)]);
    await tester.pump();
    expect(host.state!['marks'], [
      {'number': 1, 'selector': '#a', 'trace': 't1', 'part': part},
    ]);
  });

  testWidgets('the remarks sent while the page was not shown, their frames go '
      'from it as it comes back', (tester) async {
    place.marked = [shotOf(1, selector: '#a')];
    await show(tester, on: false);
    expect(host.state!['marks'], hasLength(1));
    await tester.pumpWidget(const SizedBox());
    place.show(const []);
    await show(tester, on: false);
    expect(host.state!['marks'], isEmpty);
    // Once: shown again, it is left alone.
    host.ran.clear();
    await tester.pumpWidget(const SizedBox());
    await show(tester, on: false);
    expect(host.ran, isEmpty);
  });

  testWidgets('a picture drawn anew under its name has no frame of the one '
      'before', (tester) async {
    await show(tester);
    host.chosen(
      tab,
      '1',
      part: [0, 0, 0.5, 0.5],
      pictures: ['file:///work/my%20phone.png', 'https://a.b/c.png'],
    );
    await hear(tester);
    await tester.enterText(field, 'bigger');
    await press(tester, LogicalKeyboardKey.enter);
    await pumpUntilDrawn(tester, () => place.given.isNotEmpty && !mode.adding);
    expect(place.given.single.pictures, {'my phone.png': 'first'});

    final mark = PlaceMark(
      number: 1,
      label: 'Frame 1',
      rect: const Rect.fromLTWH(1, 2, 3, 4),
      selector: '#pic',
      part: const Rect.fromLTWH(0, 0, 0.5, 0.5),
      pictures: place.given.single.pictures,
    );
    place.show([
      shotOf(1).withMarks([mark]),
    ]);
    // At once, with nothing read again.
    expect(host.state!['marks'], hasLength(1));
    expect(read, [
      ['/work/my phone.png'],
    ]);

    // Loaded anew with the same picture, then with another.
    host.events!.marks(tab, '{"kind":"ready"}');
    await hear(tester);
    expect(host.state!['marks'], hasLength(1));
    holds = 'second';
    host.events!.marks(tab, '{"kind":"ready"}');
    await hear(tester);
    expect(host.state!['marks'], isEmpty);
  });

  testWidgets('no picture come out, the field says so and keeps the words', (
    tester,
  ) async {
    await show(tester);
    await choose(tester);
    host.lost = 1000;
    await tester.enterText(field, 'bigger');
    await press(tester, LogicalKeyboardKey.enter);
    for (var i = 0; mode.adding && i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump();
    expect(place.given, isEmpty);
    expect(said(tester), 'Not added: no shot of the page came out. Try again');
    expect(mode.words.text, 'bigger');
    // And it is tried again.
    host.lost = 0;
    await press(tester, LogicalKeyboardKey.enter);
    for (var i = 0; mode.adding && i < 400; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(place.given.single.words, 'bigger');
  });

  testWidgets('Esc closes one at a time: the field, the mode, the tab, '
      'pressed in the window or in the page', (tester) async {
    await show(tester);
    for (final esc in [
      () => press(tester, LogicalKeyboardKey.escape),
      () async {
        host.say(tab, {'kind': 'esc'});
        await hear(tester);
      },
    ]) {
      if (!mode.on) mode.toggle();
      await choose(tester);
      await tester.enterText(field, 'kept');
      await esc();
      expect((mode.on, note.evaluate().length, dismissed), (true, 0, 0));
      await esc();
      expect((mode.on, dismissed), (false, 0));
    }
    expect(mode.words.text, 'kept');
    await press(tester, LogicalKeyboardKey.escape);
    expect(dismissed, 1);
  });

  testWidgets('Command with the quote turns them on and off', (tester) async {
    await show(tester, on: false);
    Future<void> quote() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(
        LogicalKeyboardKey.quoteSingle,
        physicalKey: PhysicalKeyboardKey.quote,
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
    }

    await quote();
    expect(mode.on, isTrue);
    await choose(tester);
    // From the field too, its words kept.
    await quote();
    expect(mode.on, isFalse);
    // A tab whose remarks have no place to go turns none.
    await show(tester, on: false, marks: false);
    await quote();
    expect(mode.on, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('the frames of its own remarks are on the page, and go as '
      'their lines do', (tester) async {
    await show(tester, on: false);
    place.show([
      shotOf(1, selector: '#a'),
      shotOf(2, selector: '#b', source: '/work/b.html'),
      // An element the page has no way to find.
      shotOf(3),
    ]);
    await tester.pump();
    expect(host.state!['marks'], [
      {'number': 1, 'selector': '#a', 'trace': 't1', 'part': null},
    ]);
    host.ran.clear();
    // Rung with nothing else to say: the page is left alone.
    place.show(place.marked);
    await tester.pump();
    expect(host.ran, isEmpty);
    place.show([]);
    await tester.pump();
    expect(host.state!['marks'], isEmpty);
  });

  testWidgets('a page loaded anew is told all again; an element no more in '
      'it closes the field, its words kept', (tester) async {
    await show(tester);
    await choose(tester);
    await tester.enterText(field, 'kept');
    host.ran.clear();
    host.events!.marks(tab, '{"kind":"ready"}');
    await hear(tester);
    expect(host.kinds, ['state']);
    expect(host.state!['chosen'], isNotNull);
    expect(note, findsOneWidget);

    host.place(tab, '1', null);
    await hear(tester);
    expect(note, findsNothing);
    expect(mode.words.text, 'kept');
    await choose(tester, id: '2');
    expect(tester.widget<TextField>(field).controller!.text, 'kept');
  });

  testWidgets('a tab shown again has its field back once the page says where', (
    tester,
  ) async {
    await show(tester);
    await choose(tester);
    await tester.enterText(field, 'kept');
    await tester.pumpWidget(const SizedBox());
    await show(tester);
    expect(note, findsNothing, reason: 'nowhere to stand yet');
    expect((host.state!['chosen']! as Map)['id'], '1');
    host.place(tab, '1', const Rect.fromLTWH(100, 200, 80, 40));
    await hear(tester);
    expect(tester.widget<TextField>(field).controller!.text, 'kept');
  });

  testWidgets('under the field the page frames nothing', (tester) async {
    await show(tester);
    await choose(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(note));
    await tester.pump();
    expect(host.state, containsPair('hover', false));
    await mouse.moveTo(const Offset(20, 20));
    await tester.pump();
    expect(host.state, containsPair('hover', true));
    // Closed under the pointer, the page is told of no field.
    await mouse.moveTo(tester.getCenter(note));
    await tester.pump();
    mode.close();
    await tester.pump();
    expect(host.state, containsPair('hover', true));
  });

  testWidgets('a place that takes no remark says so', (tester) async {
    await show(tester);
    place.refuse(MarkRefusal.command);
    await choose(tester);
    await tester.enterText(field, 'bigger');
    await press(tester, LogicalKeyboardKey.enter);
    expect(mode.adding, isFalse);
    expect(host.kinds, isNot(contains('stamp')));
  });
}
