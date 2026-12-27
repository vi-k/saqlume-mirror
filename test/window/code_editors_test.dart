import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/shared/dialogs/code_editor_dialog.dart';
import 'package:saqlume/window/code_editors.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/fake_native_host.dart';
import '../support/list_memory.dart';

/// `docs/records/2026-10-24-open-in-editor-design.md`: none, and nothing
/// is opened; one is opened with; of several, the remembered one, or the one
/// the owner picks and may have remembered.
void main() {
  /// A session chose it, or a hand in the settings file (task 561): the
  /// settings page listens to the editors alone.
  test('an editor chosen elsewhere is told', () {
    FakeNativeHost();
    final window = WindowController(memory: ListMemory());
    final editors = CodeEditors.native(window, NativeControl());
    var told = 0;
    editors.addListener(() => told += 1);

    window.takeSettings((layout) => layout.withCodeEditor('zed'));
    expect(window.layout.settingsOwed, isEmpty);
    expect(told, 1);

    editors.dispose();
    window.takeSettings((layout) => layout.withCodeEditor(null));
    expect(told, 1);
  });

  Future<BuildContext> contextOf(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    return tester.element(find.byType(SizedBox));
  }

  testWidgets('with no editor nothing is opened and nothing asked', (
    tester,
  ) async {
    final mac = _Mac(const []);

    final opened = await mac.editors.open(await contextOf(tester), '/p');

    expect(opened, isFalse);
    expect(mac.opened, isEmpty);
    expect(mac.asked, isEmpty);
  });

  testWidgets('the one editor there is opens without a question', (
    tester,
  ) async {
    final mac = _Mac(const [ide]);

    await mac.editors.open(
      await contextOf(tester),
      '/p/lib/main.dart',
      line: 12,
      column: 1,
    );

    expect(mac.opened, [('antigravity-ide', '/p/lib/main.dart', 12, 1)]);
    expect(mac.asked, isEmpty);
  });

  testWidgets('of several the owner is asked until he remembers one', (
    tester,
  ) async {
    final mac = _Mac(const [code, ide], answer: (editor: ide, remember: true));
    final context = await contextOf(tester);

    await mac.editors.open(context, '/p');
    expect(mac.asked, [
      [code, ide],
    ]);
    expect(mac.remembered, 'antigravity-ide');
    expect(mac.editors.without, ide);

    await mac.editors.open(context, '/q');
    expect(mac.asked, hasLength(1));
    expect(mac.opened, [
      ('antigravity-ide', '/p', null, null),
      ('antigravity-ide', '/q', null, null),
    ]);
  });

  testWidgets('a choice not remembered is asked again', (tester) async {
    final mac = _Mac(
      const [code, ide],
      answer: (editor: code, remember: false),
    );
    final context = await contextOf(tester);

    await mac.editors.open(context, '/p');
    await mac.editors.open(context, '/p');

    expect(mac.asked, hasLength(2));
    expect(mac.remembered, isNull);
    expect(mac.opened, hasLength(2));
  });

  testWidgets('a question put aside opens nothing', (tester) async {
    final mac = _Mac(const [code, ide]);

    final opened = await mac.editors.open(await contextOf(tester), '/p');

    expect(opened, isFalse);
    expect(mac.opened, isEmpty);
  });

  /// Kept, not forgotten: it opens again once it comes back.
  testWidgets('a remembered editor gone from the Mac is asked about', (
    tester,
  ) async {
    final mac = _Mac(const [code, ide], remembered: 'cursor');
    final context = await contextOf(tester);

    await mac.editors.open(context, '/p');
    expect(mac.asked, hasLength(1));
    expect(mac.remembered, 'cursor');

    mac.found = const [
      code,
      CodeEditor(id: 'cursor', name: 'Cursor', app: '/Applications/Cursor.app'),
    ];
    await mac.editors.open(context, '/p');
    expect(mac.asked, hasLength(1));
    expect(mac.opened.single.$1, 'cursor');
  });

  testWidgets('the dialog offers each editor and the tick to remember it', (
    tester,
  ) async {
    CodeEditorChoice? choice;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                choice = await showCodeEditorChoice(context, const [code, ide]),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();

    expect(find.text('Open in which editor?'), findsOneWidget);
    expect(find.text('Visual Studio Code'), findsOneWidget);
    expect(find.text('Antigravity IDE'), findsOneWidget);
    await tester.tap(find.byKey(const Key('code-editor-remember')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('code-editor-antigravity-ide')));
    await tester.pumpAndSettle();

    expect(choice, (editor: ide, remember: true));
  });

  group('a file of the console', () {
    testWidgets('with no editor the file is not read', (tester) async {
      final read = <String>[];
      final console = CodeEditorForConsole(
        _Mac(const []).editors,
        isText: (path) async {
          read.add(path);
          return true;
        },
        context: () => null,
      );

      expect(await console.takes('/p/lib/main.dart'), isFalse);
      expect(read, isEmpty);
    });

    testWidgets('with an editor, text is taken and opened at its line', (
      tester,
    ) async {
      final mac = _Mac(const [code]);
      final context = await contextOf(tester);
      final console = CodeEditorForConsole(
        mac.editors,
        isText: (path) async => path.endsWith('.dart'),
        context: () => context,
      );

      expect(await console.takes('/p/lib/main.dart'), isTrue);
      expect(await console.takes('/p/logo.png'), isFalse);
      await console.edit('/p/lib/main.dart', line: 12, column: 5);

      expect(mac.opened, [('vscode', '/p/lib/main.dart', 12, 5)]);
    });

    testWidgets('a window gone asks nothing and opens nothing', (tester) async {
      final mac = _Mac(const [code]);
      final console = CodeEditorForConsole(
        mac.editors,
        isText: (_) async => true,
        context: () => null,
        ask: (_, _) async => true,
      );

      expect(await console.askOutside('/elsewhere/notes.md'), isNull);
      await console.edit('/p/lib/main.dart');
      expect(mac.opened, isEmpty);
    });

    testWidgets('the question about a file outside has three answers', (
      tester,
    ) async {
      final answers = <bool?>[];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => answers.add(
                await showOutsideFileQuestion(context, '/elsewhere/notes.md'),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      );

      for (final press in [
        const Key('outside-file-editor'),
        const Key('outside-file-system'),
        null,
      ]) {
        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('/elsewhere/notes.md is outside'),
          findsOneWidget,
        );
        await tester.tap(
          press == null ? find.text('Cancel') : find.byKey(press),
        );
        await tester.pumpAndSettle();
      }

      expect(answers, [true, false, null]);
    });
  });
}

const code = CodeEditor(
  id: 'vscode',
  name: 'Visual Studio Code',
  app: '/Applications/Visual Studio Code.app',
);
const ide = CodeEditor(
  id: 'antigravity-ide',
  name: 'Antigravity IDE',
  app: '/Applications/Antigravity IDE.app',
);

/// What a press opened, with what, and what the owner was asked.
final class _Mac {
  _Mac(this.found, {this.remembered, this.answer});

  List<CodeEditor> found;
  String? remembered;
  final CodeEditorChoice? answer;
  final opened = <(String, String, int?, int?)>[];
  final asked = <List<CodeEditor>>[];

  late final editors = CodeEditors(
    remembered: () => remembered,
    remember: (id) => remembered = id,
    find: () async => found,
    open: (editor, path, {line, column}) async {
      opened.add((editor.id, path, line, column));
      return true;
    },
    ask: (_, editors) async {
      asked.add(editors);
      return answer;
    },
  );
}
