import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/window/html_page_view.dart';
import 'package:saqlume/window/window_layout.dart';

/// An html file in a tab (task 394): the native page it asks for, a new one
/// for another file, and Esc.
void main() {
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
