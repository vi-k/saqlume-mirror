import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/project/folder_watcher.dart';
import 'package:saqlume/window/html_page_view.dart';
import 'package:saqlume/window/page_host.dart';
import 'package:saqlume/window/window_layout.dart';

/// An html file in a tab (task 394): the native page it asks for, a new one
/// for another file, and Esc.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  _freshness();

  /// What the window's engine was asked: `create` with its view type and
  /// parameters, `dispose` with the view's id.
  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform_views, null);
  });

  /// The parameters each page was made with, decoded.
  List<Object?> made() => [
    for (final call in calls)
      if (call.method == 'create')
        const StandardMessageCodec().decodeMessage(
          ByteData.sublistView((call.arguments as Map)['params'] as Uint8List),
        ),
  ];

  List<String?> viewTypes() => [
    for (final call in calls)
      if (call.method == 'create')
        (call.arguments as Map)['viewType'] as String?,
  ];

  int disposed() => calls.where((call) => call.method == 'dispose').length;

  bool inGit(String path) => path == '/work/.git';

  Future<void> show(
    WidgetTester tester,
    String path, {
    VoidCallback? onDismiss,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HtmlPageView(
          key: ValueKey(path),
          path: path,
          onDismiss: onDismiss,
          exists: inGit,
        ),
      ),
    );
    await tester.pump();
  }

  test('a page reads the root of its checkout, or its folder outside one', () {
    expect(
      HtmlPageView.arguments('/work/deck/local/deck.html', exists: inGit),
      {'path': '/work/deck/local/deck.html', 'root': '/work'},
    );
    expect(HtmlPageView.arguments('/tmp/notes/a.html', exists: inGit), {
      'path': '/tmp/notes/a.html',
      'root': '/tmp/notes',
    });
    expect(HtmlPageView.arguments('/a.html', exists: inGit), {
      'path': '/a.html',
      'root': '/',
    });
  });

  test('a page with a tab is made with the tab\'s key', () {
    expect(
      HtmlPageView.arguments(
        '/work/a.html',
        tab: htmlTabKey('job:1', '/work/a.html'),
        exists: inGit,
      ),
      {'path': '/work/a.html', 'root': '/work', 'key': 'job:1\n/work/a.html'},
    );
  });

  test('a page is made where it was read before a restart', () {
    expect(
      HtmlPageView.arguments(
        '/work/a.html',
        tab: 'k',
        place: 640,
        anchor: '#/3',
        exists: inGit,
      ),
      {
        'path': '/work/a.html',
        'root': '/work',
        'key': 'k',
        'place': 640,
        'anchor': '#/3',
      },
    );
  });

  /// The owner's answer of 2026-12-17: «А: страница живёт, пока вкладка
  /// открыта». The window names the open html tabs; the pages of the others
  /// go.
  group('the pages of the open tabs', () {
    late List<Object?> kept;
    const channel = MethodChannel(HtmlPages.channelName);

    setUp(() {
      kept = [];
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'keep');
            kept.add(Set.of(call.arguments as List));
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    Map<String, FileTabs> tabs(Map<String, List<String>> rows) => {
      for (final MapEntry(:key, :value) in rows.entries)
        key: FileTabs(files: value, shown: value.firstOrNull),
    };

    test('are the html tabs of every row, a row\'s and a file\'s', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(
        HtmlPages.open(
          tabs({
            'job:1': ['/w/a.html', '/w/notes.md', '/w/b.HTM'],
            'job:2': ['/w/a.html', '/w/shot.png'],
            'job:3': [],
          }),
        ),
        {'job:1\n/w/a.html', 'job:1\n/w/b.HTM', 'job:2\n/w/a.html'},
      );
    });

    test('are told when they change, and only then', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final pages = HtmlPages();

      pages.keep(
        tabs({
          'job:1': ['/w/a.html', '/w/n.md'],
        }),
      );
      pages.keep(
        tabs({
          'job:1': ['/w/n.md', '/w/a.html'],
        }),
      );
      pages.keep(
        tabs({
          'job:1': ['/w/a.html'],
          'job:2': ['/w/n.md'],
        }),
      );
      pages.keep(
        tabs({
          'job:1': ['/w/n.md'],
        }),
      );
      pages.keep(tabs({}));
      await Future<void>.delayed(Duration.zero);

      expect(kept, [
        {'job:1\n/w/a.html'},
        <String>{},
      ]);
    });

    test('hand on an address a page went to away from itself', () async {
      final pages = HtmlPages();
      final opened = <Uri>[];
      pages.listen(open: opened.add);
      addTearDown(pages.dispose);

      Future<void> say(MethodCall call) => TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .handlePlatformMessage(
            HtmlPages.channelName,
            const StandardMethodCodec().encodeMethodCall(call),
            (_) {},
          );
      await say(const MethodCall('open', 'https://example.com/a#b'));
      await say(const MethodCall('open', 'file:///w/next.html'));
      await say(const MethodCall('other', 'https://example.com/c'));

      expect(opened, [
        Uri.parse('https://example.com/a#b'),
        Uri.parse('file:///w/next.html'),
      ]);
    });

    test("hand on where a page is read, its tab's row and file", () async {
      final pages = HtmlPages();
      final placed = <String>[];
      pages.listen(
        open: (_) {},
        place: (row, path, place, anchor) =>
            placed.add('$row|$path|$place|${anchor ?? '-'}'),
      );
      addTearDown(pages.dispose);

      Future<void> say(Object? arguments) => TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .handlePlatformMessage(
            HtmlPages.channelName,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('place', arguments),
            ),
            (_) {},
          );
      await say({'key': 'job:1\n/w/a.html', 'place': 640, 'anchor': '#/3'});
      await say({'key': 'job:1\n/w/a.html', 'place': 0, 'anchor': ''});
      await say({'key': 'job:1\n/w/a.html', 'place': 5});
      // Neither a key of a tab, nor a place.
      await say({'key': '/w/a.html', 'place': 9, 'anchor': '#x'});
      await say({'key': 'job:1\n/w/a.html', 'place': -1});
      await say({'key': 'job:1\n/w/a.html', 'place': '9'});
      await say('job:1\n/w/a.html');

      expect(placed, [
        'job:1|/w/a.html|640|#/3',
        'job:1|/w/a.html|0|-',
        'job:1|/w/a.html|5|-',
      ]);
    });
  });

  // Task 647: what the remarks on a page ask of the Mac's side.
  group('the side of the pages on the Mac', () {
    const channel = MethodChannel(HtmlPages.channelName);
    const host = ChannelPageHost();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('runs a script, gives the keys, and hands on the lines', () async {
      final asked = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        asked.add(call);
        return null;
      });
      host
        ..run('a', 'x;')
        ..takeKeys('a');
      await Future<void>.delayed(Duration.zero);
      expect(asked, [
        isMethodCall('run', arguments: {'key': 'a', 'script': 'x;'}),
        isMethodCall('takeKeys', arguments: 'a'),
      ]);

      final said = <(String, String)>[];
      host.listen((
        open: (_) {},
        press: (_) {},
        place: (_, _, _) {},
        marks: (key, line) => said.add((key, line)),
      ));
      addTearDown(host.stop);
      for (final arguments in [
        {'key': 'a', 'said': '{}'},
        {'key': 'a', 'said': 7},
        'a',
      ]) {
        await messenger.handlePlatformMessage(
          HtmlPages.channelName,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('marks', arguments),
          ),
          (_) {},
        );
      }
      expect(said, [('a', '{}')]);
    });

    test('gives a picture of a page, its pixels red first', () async {
      Map<String, Object>? answer;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'shoot');
        expect(call.arguments, {'key': 'a'});
        return answer;
      });
      answer = {
        'width': 2,
        'height': 1,
        'pixels': Uint8List.fromList([229, 72, 77, 255, 0, 0, 255, 255]),
      };
      final image = (await host.shoot('a'))!;
      expect((image.width, image.height), (2, 1));
      expect((await image.toByteData())!.buffer.asUint8List(), [
        229, 72, 77, 255, 0, 0, 255, 255, //
      ]);
      image.dispose();
      for (answer in <Map<String, Object>?>[
        null,
        {'width': 2, 'height': 2, 'pixels': Uint8List(8)},
        {'width': 0, 'height': 0, 'pixels': Uint8List(0)},
      ]) {
        expect(await host.shoot('a'), isNull);
      }
      messenger.setMockMethodCallHandler(channel, null);
      expect(await host.shoot('a'), isNull, reason: 'no side at all');
    });
  });

  testWidgets('the native page is asked for with the file and its root', (
    tester,
  ) async {
    await show(tester, '/work/deck/local/deck.html');

    expect(viewTypes(), [HtmlPageView.viewType]);
    expect(made(), [
      {'path': '/work/deck/local/deck.html', 'root': '/work'},
    ]);
  });

  // The owner on 2026-12-17: «меню (правая кнопка мыши) не уходит при нажатии
  // в поле страницы». A press in the native page never comes to Flutter: the
  // native side tells of it.
  testWidgets('a press in the page closes a menu and is no tap', (
    tester,
  ) async {
    final pages = HtmlPages()..listen(open: (_) {});
    addTearDown(pages.dispose);
    final menu = MenuController();
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              MenuAnchor(
                controller: menu,
                menuChildren: [
                  MenuItemButton(onPressed: () {}, child: const Text('item')),
                ],
                child: const Text('tab'),
              ),
              Expanded(
                child: GestureDetector(
                  onTap: () => taps++,
                  child: const HtmlPageView(path: '/work/a.html', exists: _no),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    menu.open();
    await tester.pump();
    expect(find.text('item'), findsOneWidget);

    Future<void> press(Object? arguments) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        HtmlPages.channelName,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('press', arguments),
        ),
        (_) {},
      );
      await tester.pump();
    }

    // Not a point: nothing is pressed.
    await press({'x': 700});
    expect(menu.isOpen, isTrue);

    await press({'x': 700.0, 'y': 500.0});
    expect(menu.isOpen, isFalse);
    expect(find.text('item'), findsNothing);
    expect(taps, 0);

    // The next one is heard as well: the press before it is over.
    menu.open();
    await tester.pump();
    await press({'x': 700, 'y': 400});
    expect(menu.isOpen, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(taps, 0);
  });

  testWidgets('another file makes another page', (tester) async {
    await show(tester, '/work/a.html');
    await show(tester, '/work/b.html');

    expect(made(), [
      {'path': '/work/a.html', 'root': '/work'},
      {'path': '/work/b.html', 'root': '/work'},
    ]);
    expect(disposed(), 1);
  });

  testWidgets('Esc closes a fleeting tab', (tester) async {
    var dismissed = 0;
    await show(tester, '/work/a.html', onDismiss: () => dismissed++);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(dismissed, 1);

    // With a modifier it is not the bare Esc that closes.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(dismissed, 1);
  });

  testWidgets('Esc of a tab that stays goes past the page', (tester) async {
    await show(tester, '/work/a.html');

    expect(
      await tester.sendKeyEvent(LogicalKeyboardKey.escape),
      isFalse,
      reason: 'not handled',
    );
  });
}

/// A page loads anew when its file or a resource beside it is written: the
/// owner's answer of 2026-12-16, «Б: html и ресурсы в его папке».
void _freshness() {
  group('the pages load anew', () {
    late Directory room;
    late List<List<String>> reloads;
    const channel = MethodChannel(HtmlPages.channelName);

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      room = Directory.systemTemp.createTempSync('saqlume-html-pages');
      reloads = [];
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'reload') {
              reloads.add((call.arguments as List).cast<String>()..sort());
            }
            return null;
          });
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      room.deleteSync(recursive: true);
    });

    /// Pages open on [files] in a row, watching their folders.
    Future<HtmlPages> open(List<String> files) async {
      final pages = HtmlPages(settle: const Duration(milliseconds: 50));
      addTearDown(pages.dispose);
      pages.keep({'row': FileTabs(files: files, shown: files.first)});
      for (final folder in {for (final file in files) File(file).parent.path}) {
        await FolderWatcher.shared.ready(folder);
      }
      return pages;
    }

    /// Waits for [count] reloads, up to five seconds, and a while after
    /// for any more.
    Future<void> settled(int count) async {
      final until = DateTime.now().add(const Duration(seconds: 5));
      while (reloads.length < count && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }

    File file(String name, [String text = '']) =>
        File('${room.path}/$name')..writeAsStringSync(text);

    test('the page written, and only it', () async {
      final a = file('a.html', '<p>a</p>');
      final b = file('b.html', '<p>b</p>');
      await open([a.path, b.path]);

      a.writeAsStringSync('<p>a, again</p>');
      await settled(1);

      expect(reloads, [
        ['row\n${a.path}'],
      ]);
    });

    test('every page of the folder for a resource beside them', () async {
      final a = file('a.html');
      final b = file('b.html');
      final style = file('deck.css');
      await open([a.path, b.path]);

      style.writeAsStringSync('p { color: red }');
      await settled(1);

      expect(reloads, [
        ['row\n${a.path}', 'row\n${b.path}'],
      ]);
    });

    test('not for a log, nor another page, nor a folder further', () async {
      final a = file('a.html');
      final log = file('check.log');
      final other = file('other.html');
      Directory('${room.path}/assets').createSync();
      final further = File('${room.path}/assets/deck.css')
        ..writeAsStringSync('');
      await open([a.path]);

      log.writeAsStringSync('ok');
      other.writeAsStringSync('<p>other</p>');
      further.writeAsStringSync('p { color: red }');
      await settled(0);

      expect(reloads, isEmpty);
    });

    test('once for writes in a row', () async {
      final a = file('a.html');
      final style = file('deck.css');
      await open([a.path]);

      a.writeAsStringSync('<p>1</p>');
      style.writeAsStringSync('p {}');
      a.writeAsStringSync('<p>2</p>');
      await settled(1);

      expect(reloads, [
        ['row\n${a.path}'],
      ]);
    });

    // Task 394, review: a build that clears its folder ended the watch, and
    // the page stood old from then on, with no sign of it.
    test('again once its folder is made anew', () async {
      final site = Directory('${room.path}/site')..createSync();
      final page = File('${site.path}/a.html')..writeAsStringSync('<p>1</p>');
      await open([page.path]);

      site.deleteSync(recursive: true);
      // Long enough for the watch to end before the folder is back.
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(reloads, isEmpty);

      site.createSync();
      page.writeAsStringSync('<p>2</p>');
      await settled(1);
      expect(reloads, isNotEmpty, reason: 'the page built anew');

      // And it is watched from then on.
      final before = reloads.length;
      page.writeAsStringSync('<p>3, longer</p>');
      await settled(before + 1);
      expect(reloads.length, greaterThan(before));
      expect(reloads.last, ['row\n${page.path}']);
    });

    test('not once its tab is closed while its folder is gone', () async {
      final site = Directory('${room.path}/site')..createSync();
      final page = File('${site.path}/a.html')..writeAsStringSync('<p>1</p>');
      final pages = await open([page.path]);

      site.deleteSync(recursive: true);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      pages.keep(const {});
      final started = FolderWatcher.shared.started;
      site.createSync();
      page.writeAsStringSync('<p>2</p>');
      // Past the next look for the folder.
      await Future<void>.delayed(const Duration(milliseconds: 1300));

      expect(reloads, isEmpty);
      expect(
        FolderWatcher.shared.started,
        started,
        reason: 'nobody looks for it any more',
      );
    });

    test(
      'not for a page whose file is gone: it shows what it read last',
      () async {
        final a = file('a.html');
        await open([a.path]);

        a.deleteSync();
        await settled(0);

        expect(reloads, isEmpty);
      },
    );
  });
}

bool _no(String path) => false;
