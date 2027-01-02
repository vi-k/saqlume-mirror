import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/window/html_page_view.dart';
import 'package:saqlume/window/linux_pages.dart';
import 'package:saqlume/window/page_host.dart';
import 'package:wayland_native_view/wayland_native_view.dart';

import '../support/mark_fixtures.dart';

/// saqlume-page as a case sees it: what it was told, and what it says when
/// the case makes it.
class FakeRun implements PageRun {
  FakeRun({this.quits = true, this.controller});

  /// Whether it exits when told to quit.
  final bool quits;

  /// Its compositor, made over the package's mocked channel by a case that
  /// draws the view: the package makes one only on Linux.
  @override
  final WaylandNativeViewController? controller;

  final sent = <Map<String, Object?>>[];
  final watches = <bool>[];
  final keyboards = <(PageKeyboard, bool)>[];
  var disposed = false;
  final _lines = StreamController<String>.broadcast();
  final _exit = Completer<int>();
  final _presented = StreamController<int>.broadcast();

  void say(Map<String, Object?> line) => _lines.add(jsonEncode(line));
  void present(int seq) => _presented.add(seq);
  void exit([int code = 0]) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  List<String> get told => [for (final line in sent) line.keys.first];

  @override
  Stream<String> get lines => _lines.stream;

  @override
  void send(Map<String, Object?> line) {
    sent.add(line);
    if (line.containsKey('quit') && quits) exit();
  }

  @override
  Future<int> get exitCode => _exit.future;

  @override
  Stream<int> get presented => _presented.stream;

  @override
  Future<void> watchPresented(bool on) async => watches.add(on);

  @override
  Future<void> setKeyboard(
    PageKeyboard keyboard, {
    required bool names,
  }) async => keyboards.add((keyboard, names));

  /// What the compositor shows, written by a capture; nothing where null.
  List<int>? frame;

  @override
  Future<bool> capture(String path) async {
    final frame = this.frame;
    if (frame == null) return false;
    File(path).writeAsBytesSync(frame);
    return true;
  }

  @override
  Future<void> dispose() async => disposed = true;
}

/// Lets the microtasks and the zero timers run.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 1));

void main() {
  late List<FakeRun> runs;
  late List<String> notes;
  late LinuxPages pages;
  late StreamSubscription<String> noting;
  Object? failStart;
  late List<PageKeyboard?> startedWith;
  Object? plasma;
  WaylandNativeViewController? compositor;

  LinuxPages make({
    bool engine = true,
    bool quits = true,
    Future<bool> Function(String program)? check,
  }) {
    final made = LinuxPages(
      program: '/bundle/lib/saqlume-page',
      check: check ?? (_) async => engine,
      keyboard: () async => pageKeyboardFrom(plasma),
      start: (_, keyboard) async {
        startedWith.add(keyboard);
        if (failStart case final error?) throw error;
        final run = FakeRun(quits: quits, controller: compositor);
        runs.add(run);
        return run;
      },
      quitWait: const Duration(milliseconds: 60),
      presentWait: const Duration(milliseconds: 30),
    );
    noting = made.notes.listen(notes.add);
    return made;
  }

  setUp(() {
    runs = [];
    notes = [];
    failStart = null;
    startedWith = [];
    plasma = null;
    compositor = null;
    pages = make();
  });

  tearDown(() => noting.cancel());

  const a = 'row\n/w/a.html';
  const b = 'row\n/w/b.html';
  Map<String, Object?> args(String path) => {'path': path, 'root': '/w'};

  test('the engine is whatever --check answered, asked once', () async {
    var asked = 0;
    final checked = LinuxPages(
      check: (_) async {
        asked++;
        return true;
      },
    );
    expect(checked.engine.value, isNull);
    await checked.check();
    await checked.check();
    expect(checked.engine.value, isTrue);
    expect(asked, 1);
    final failing = LinuxPages(check: (_) async => throw StateError('no'));
    await failing.check();
    expect(failing.engine.value, isFalse);
  });

  test('a page asks the engine first, and none is shown without it', () async {
    final shown = pages.show(a, args('/w/a.html'));
    await settle();
    expect(pages.engine.value, isTrue, reason: 'asked by the show');
    expect(runs, hasLength(1));
    runs.single
      ..say({'shown': a})
      ..present(1);
    expect(await shown, isTrue);

    pages = make(engine: false);
    expect(await pages.show(a, args('/w/a.html')), isFalse);
    expect(runs, hasLength(1));
  });

  // Task 410, review round 2: the tab went while --check was being asked,
  // and the answer brought its page back to a program nobody looks at.
  test('a tab closed before --check answered starts no program', () async {
    unawaited(noting.cancel());
    final answer = Completer<bool>();
    pages = make(check: (_) => answer.future);
    final shown = pages.show(a, args('/w/a.html'));
    pages.keep([]);
    answer.complete(true);
    await settle();
    expect(runs, isEmpty);
    expect(await shown, isFalse);
    expect(pages.engine.value, isTrue, reason: 'the engine is there still');
  });

  test('a page opens once, then shows on a frame after the word', () async {
    await pages.check();
    final shown = pages.show(a, args('/w/a.html'));
    await settle();
    final run = runs.single;
    expect(run.told, ['open', 'show']);
    expect(run.sent.first, {'open': a, 'path': '/w/a.html', 'root': '/w'});
    expect(run.watches, [true]);

    var done = false;
    unawaited(shown.then((_) => done = true));
    run.say({'shown': a});
    await settle();
    expect(done, isFalse, reason: 'the texture waits for a frame after it');
    run.present(7);
    expect(await shown, isTrue);
    expect(run.watches, [true, false]);

    // Shown again: the program has it, it is not opened twice.
    final again = pages.show(a, args('/w/a.html'));
    await settle();
    run.say({'shown': a});
    expect(await again, isTrue, reason: 'without a frame, a moment after');
    expect(run.told, ['open', 'show', 'show']);
  });

  test(
    'the place a page tells goes to the window and to its next open',
    () async {
      final placed = <(String, int, String?)>[];
      pages.listen((
        open: (_) {},
        press: (_) {},
        place: (key, at, anchor) => placed.add((key, at, anchor)),
        marks: (_, _) {},
      ));
      await pages.check();
      final shown = pages.show(a, args('/w/a.html'));
      await settle();
      runs.single
        ..say({'shown': a})
        ..present(1);
      await shown;
      runs.single.say({'place': a, 'at': 120, 'anchor': '#part'});
      runs.single.say({'place': a, 'at': 300, 'anchor': '#'});
      await settle();
      expect(placed, [(a, 120, '#part'), (a, 300, null)]);

      // The program ends unasked, after a page: the next show starts it again,
      // the page where it was read.
      runs.single.exit(1);
      await settle();
      expect(runs.single.disposed, isTrue);
      expect(pages.engine.value, isTrue);
      expect(notes, ['ended']);
      unawaited(pages.show(a, args('/w/a.html')));
      await settle();
      expect(runs, hasLength(2));
      expect(runs.last.sent.first, {
        'open': a,
        'path': '/w/a.html',
        'root': '/w',
        'place': 300,
      });
    },
  );

  test('a program that ends before a page leaves the engine off', () async {
    await pages.check();
    final shown = pages.show(a, args('/w/a.html'));
    await settle();
    runs.single.exit(127);
    expect(await shown, isFalse);
    await settle();
    expect(pages.engine.value, isFalse);
    expect(notes, ['engine failed: ended before a page']);
    expect(await pages.show(a, args('/w/a.html')), isFalse);
    expect(runs, hasLength(1));
  });

  test('a compositor that cannot be made leaves the engine off', () async {
    failStart = PlatformException(code: 'create_failed');
    await pages.check();
    expect(await pages.show(a, args('/w/a.html')), isFalse);
    await settle();
    expect(pages.engine.value, isFalse);
    expect(notes, ['engine failed: create_failed']);
  });

  test(
    'keep closes the pages of tabs gone, and quits with none left',
    () async {
      await pages.check();
      for (final key in [a, b]) {
        final shown = pages.show(key, args(key.split('\n').last));
        await settle();
        runs.single
          ..say({'shown': key})
          ..present(1);
        await shown;
      }
      pages.keep([a]);
      expect(runs.single.sent.last, {'close': b});
      pages.reload([a, b]);
      expect(runs.single.sent.last, {
        'reload': [a],
      });
      pages.keep([]);
      await settle();
      expect(runs.single.sent.last, {'quit': true});
      expect(runs.single.disposed, isTrue);
      expect(notes, isEmpty, reason: 'asked to go, it went');
    },
  );

  // Task 406: a link to a place in a page's file sends the program's page
  // there; a page not opened yet opens there, at its top.
  test(
    'go sends an open page to a place, and opens one not open there',
    () async {
      await pages.check();
      final shown = pages.show(a, {...args('/w/a.html'), 'place': 640});
      await settle();
      runs.single
        ..say({'shown': a})
        ..present(1);
      await shown;
      pages.go(a, '?lang=ru#x');
      expect(runs.single.sent.last, {'go': a, 'at': '?lang=ru#x'});
      pages.go(a, 'not a place');
      expect(runs.single.sent.last, {'go': a, 'at': '?lang=ru#x'});

      // A page the program has not open, its run gone: it opens where the
      // link sent it, at its top, the place it was read at let go.
      await pages.quit();
      pages.go(a, '#y');
      expect(runs, hasLength(1), reason: 'no run is asked for a page closed');
      final again = pages.show(a, {...args('/w/a.html'), 'place': 640});
      await settle();
      expect(runs.last.sent.first, {
        'open': a,
        'path': '/w/a.html',
        'root': '/w',
        'anchor': '#y',
      });
      runs.last
        ..say({'shown': a})
        ..present(1);
      await again;
    },
  );

  test(
    'a program that does not quit in time goes with its compositor',
    () async {
      pages = make(quits: false);
      await pages.check();
      unawaited(pages.show(a, args('/w/a.html')));
      await settle();
      await pages.quit();
      expect(runs.single.sent.last, {'quit': true});
      expect(runs.single.disposed, isTrue);
      expect(notes, ['did not quit in time']);
    },
  );

  // Task 647: the remarks on a page.
  test('a script goes to an open page, and its lines to the window', () async {
    final said = <(String, String)>[];
    pages.listen((
      open: (_) {},
      press: (_) {},
      place: (_, _, _) {},
      marks: (key, line) => said.add((key, line)),
    ));
    pages.run(a, 'x');
    await pages.check();
    unawaited(pages.show(a, args('/w/a.html')));
    await settle();
    pages
      ..run(a, 'one;')
      ..run(b, 'two;');
    expect(runs.single.told, ['open', 'show', 'script']);
    expect(runs.single.sent.last, {'script': a, 'text': 'one;'});
    runs.single
      ..say({'marks': a, 'said': '{"kind":"esc"}'})
      ..say({'marks': a});
    await settle();
    expect(said, [(a, '{"kind":"esc"}')]);
  });

  test('a picture is of the page shown, and leaves no file', () async {
    Set<String> left() => {
      for (final one in Directory.systemTemp.listSync())
        if (one.path.contains('saqlume-page-shot')) one.path,
    };
    final before = left();
    expect(await pages.shoot(a), isNull);
    await pages.check();
    unawaited(pages.show(a, args('/w/a.html')));
    await settle();
    expect(await pages.shoot(a), isNull, reason: 'no frame was written');
    runs.single.frame = [1, 2, 3];
    expect(await pages.shoot(a), isNull, reason: 'no picture');
    runs.single.frame = await pictureOf(40, 30);
    final image = (await pages.shoot(a))!;
    expect((image.width, image.height), (40, 30));
    image.dispose();

    unawaited(pages.show(b, args('/w/b.html')));
    await settle();
    expect(await pages.shoot(a), isNull, reason: 'another page is shown');
    await settle();
    expect(left().difference(before), isEmpty);
  });

  test('a link away goes to the window, Esc to the tab shown', () async {
    final opened = <String>[];
    pages.listen((
      open: opened.add,
      press: (_) {},
      place: (_, _, _) {},
      marks: (_, _) {},
    ));
    await pages.check();
    var escs = 0;
    unawaited(pages.show(a, args('/w/a.html'), onEsc: () => escs++));
    await settle();
    runs.single
      ..say({'go': 'https://example.com/'})
      ..say({'esc': a})
      ..say({'esc': b})
      ..say({'not': 'a word of its'});
    await settle();
    expect(opened, ['https://example.com/']);
    expect(escs, 1);
    pages.hide(a);
    runs.single.say({'esc': a});
    await settle();
    expect(escs, 1);
    pages.edit('copy');
    expect(runs.single.sent.last, {'edit': 'copy'});
  });

  test('the page types in Plasma\'s layouts, and follows them', () async {
    plasma = {
      'layout': 'us,ru',
      'variant': ',',
      'options': 'grp:alt_shift_toggle',
      'model': 'pc105',
      'group': 1,
    };
    await pages.check();
    unawaited(pages.show(a, args('/w/a.html')));
    await settle();
    expect(startedWith.single, (
      layout: 'us,ru',
      variant: ',',
      options: 'grp:alt_shift_toggle',
      model: 'pc105',
      group: 1,
    ));

    // A switch keeps the names: only the group goes.
    pages.keyboardChanged({...plasma! as Map, 'group': 0});
    // A new list goes whole.
    pages.keyboardChanged({...plasma! as Map, 'layout': 'us,de', 'group': 0});
    pages.keyboardChanged('not a keyboard');
    await settle();
    expect(runs.single.keyboards.map((k) => (k.$1.layout, k.$1.group, k.$2)), [
      ('us,ru', 0, false),
      ('us,de', 0, true),
    ]);
  });

  testWidgets('a tab on Linux shows its page by its key, and closes on Esc', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    var dismissed = 0;
    await tester.runAsync(pages.check);
    await tester.pumpWidget(
      LinuxPageView(
        pageKey: a,
        arguments: HtmlPageView.arguments('/w/a.html', place: 40),
        onDismiss: () => dismissed++,
        pages: pages,
      ),
    );
    await tester.runAsync(settle);
    expect(runs.single.sent.first, {
      'open': a,
      'path': '/w/a.html',
      'root': '/w',
      'place': 40,
    });
    expect(runs.single.sent[1], {'show': a});
    runs.single.say({'esc': a});
    await tester.runAsync(settle);
    expect(dismissed, 1);

    // The view gone, its Esc goes with it.
    await tester.pumpWidget(const SizedBox());
    runs.single.say({'esc': a});
    await tester.runAsync(settle);
    expect(dismissed, 1);
  });

  group('a tab on Linux with its compositor', () {
    const channel = MethodChannel('wayland_native_view');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    // The package makes a compositor only on Linux: the stand and CI's
    // window-linux job run these (scripts/check-linux-window.sh).
    final skip = Platform.isLinux ? null : 'the package makes views on Linux';

    setUp(() async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'create') return null;
        return <String, Object?>{
          'viewId': 1,
          'textureId': 7,
          'socketName': 'wnv-case',
          'socketPath': '/run/user/1000/wnv-case',
        };
      });
      compositor = await WaylandNativeViewController.create();
    });

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> view(WidgetTester tester) async {
      await tester.runAsync(pages.check);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LinuxPageView(
            pageKey: a,
            arguments: HtmlPageView.arguments('/w/a.html'),
            pages: pages,
          ),
        ),
      );
      await tester.runAsync(settle);
      await tester.pump();
    }

    Future<void> shown(WidgetTester tester) async {
      runs.single.say({'shown': a});
      await tester.runAsync(settle);
      runs.single.present(1);
      await tester.runAsync(settle);
      await tester.pump();
    }

    // Task 410, review round 1: the view, not yet taken away, heard the
    // program go and started it again with the page just closed.
    testWidgets(
      'the last tab let go, its page does not come back',
      skip: skip != null,
      (tester) async {
        await view(tester);
        await shown(tester);
        pages.keep([]);
        await tester.runAsync(settle);
        await tester.pump();
        expect(runs, hasLength(1), reason: 'let go, not fallen');
      },
    );

    testWidgets(
      'a program that fell after a page is started again by its view',
      skip: skip != null,
      (tester) async {
        await view(tester);
        await shown(tester);
        runs.single.exit(1);
        await tester.runAsync(settle);
        await tester.pump();
        expect(runs, hasLength(2));
        expect(runs.last.told, ['open', 'show']);
      },
    );

    // Task 410, review round 1: a texture under Opacity 0 is not painted,
    // and one not painted gets no frame to wait for.
    testWidgets(
      'the page waits for its frame covered, its texture painted',
      skip: skip != null,
      (tester) async {
        await view(tester);
        expect(tester.layers.whereType<TextureLayer>(), isNotEmpty);
        expect(find.byType(ColoredBox), findsOneWidget, reason: 'covered');
        await shown(tester);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pump();
        expect(find.byType(ColoredBox), findsNothing, reason: 'shown');
      },
    );
  });

  test('Control-Tab stays in the window; other keys go to the page', () {
    KeyDownEvent down(LogicalKeyboardKey key, PhysicalKeyboardKey at) =>
        KeyDownEvent(
          physicalKey: at,
          logicalKey: key,
          timeStamp: Duration.zero,
        );
    final tab = down(LogicalKeyboardKey.tab, PhysicalKeyboardKey.tab);
    final keys = _Keys();
    expect(LinuxPageView.isWindowKey(tab, keys), isFalse);
    keys.control = true;
    expect(LinuxPageView.isWindowKey(tab, keys), isTrue);
    expect(
      LinuxPageView.isWindowKey(
        down(LogicalKeyboardKey.keyC, PhysicalKeyboardKey.keyC),
        keys,
      ),
      isFalse,
    );
    keys.alt = true;
    expect(LinuxPageView.isWindowKey(tab, keys), isFalse);
  });

  test('the Mac host and Linux one meet the same PageHost', () {
    expect(pages, isA<PageHost>());
    expect(const ChannelPageHost(), isA<PageHost>());
  });
}

/// A keyboard whose modifiers a case sets.
class _Keys extends HardwareKeyboard {
  var control = false;
  var alt = false;

  @override
  bool get isControlPressed => control;

  @override
  bool get isAltPressed => alt;

  @override
  bool get isMetaPressed => false;
}
