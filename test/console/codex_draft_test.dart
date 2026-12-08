import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/codex_draft.dart';

void main() {
  late Directory temporary;
  late String script;
  late String own;
  late String file;

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('codex_draft_test');
    script = '${temporary.path}/codex-editor';
    File(script).writeAsStringSync(codexEditorScript);
    own = '${temporary.path}/terminals/t0000000a';
    Directory(own).createSync(recursive: true);
    file = '${temporary.path}/codex-draft-seed.md';
  });

  tearDown(() => temporary.deleteSync(recursive: true));

  /// The script as codex runs it on Ctrl-G: [seed] in its file, the file
  /// its last argument; what it left there, and its status.
  Future<({int status, String file})> edit(
    String seed, {
    Map<String, String> environment = const {},
  }) async {
    File(file).writeAsStringSync(seed);
    final result = await Process.run(
      '/bin/sh',
      [script, file],
      environment: {'SAQLUME_DRAFTS': own, ...environment},
      includeParentEnvironment: false,
    );
    return (status: result.exitCode, file: File(file).readAsStringSync());
  }

  const draft = 'first line\n\n  second, after a blank one\n';

  test('asked, it copies the draft out and leaves codex its own', () async {
    File('$own/$codexDraftAsk').writeAsStringSync('');

    final edited = await edit(draft);

    expect(edited.status, 0);
    expect(edited.file, draft);
    expect(File('$own/$codexDraftTaken').readAsStringSync(), draft);
    expect(File('$own/$codexDraftAsk').existsSync(), isFalse);
  });

  test('given a draft, it puts it into an empty composer', () async {
    File('$own/$codexDraftPut').writeAsStringSync(draft);

    final edited = await edit('');

    expect(edited.status, 0);
    expect(edited.file, draft);
    expect(codexDraftGiven(own), isTrue);
  });

  test('what the owner typed meanwhile stays, after the kept draft', () async {
    File('$own/$codexDraftPut').writeAsStringSync('kept');

    final edited = await edit('typed');

    expect(edited.file, 'kept\ntyped');
  });

  test("unasked, it opens the owner's editor, his VISUAL first", () async {
    final visual = await edit(
      'seed',
      environment: {
        'SAQLUME_VISUAL': "/bin/sh -c 'printf visual > \"\$0\"'",
        'EDITOR': "/bin/sh -c 'printf editor > \"\$0\"'",
      },
    );
    expect(visual, (status: 0, file: 'visual'));

    final editor = await edit(
      'seed',
      environment: {'EDITOR': "/bin/sh -c 'printf editor > \"\$0\"'"},
    );
    expect(editor, (status: 0, file: 'editor'));
  });

  test('unasked and with no editor of the owner\'s, it refuses, as codex '
      'does with none', () async {
    final edited = await edit('seed');

    expect(edited.status, isNot(0));
    expect(edited.file, 'seed');
  });

  test("codex's VISUAL is sh and the script, quoted as shlex splits it", () {
    expect(
      codexVisual("/Users/owner/Library/Application Support/it's"),
      "/bin/sh '/Users/owner/Library/Application Support/it'\\''s/shells/"
      "codex-editor'",
    );
  });

  group('taking the draft', () {
    test('Ctrl-G asks codex, and the script hands it over', () async {
      final typed = <String>[];
      final text = await takeCodexDraft(own, (keys) {
        typed.add(keys);
        // Codex runs its editor on Ctrl-G.
        File(file).writeAsStringSync(draft);
        Process.runSync(
          '/bin/sh',
          [script, file],
          environment: {'SAQLUME_DRAFTS': own},
        );
      }, within: const Duration(seconds: 1));

      expect(typed, [codexEditorKey]);
      expect(text, draft);
      expect(File('$own/$codexDraftTaken').existsSync(), isFalse);
    });

    test('a codex that lets Ctrl-G pass hands nothing, and the ask goes, so '
        "a Ctrl-G of the owner's later is his", () async {
      final text = await takeCodexDraft(
        own,
        (_) {},
        within: const Duration(milliseconds: 200),
      );

      expect(text, isNull);
      expect(File('$own/$codexDraftAsk').existsSync(), isFalse);
    });

    test('a draft of an earlier ask is not this one', () async {
      File('$own/$codexDraftTaken').writeAsStringSync('stale');

      final text = await takeCodexDraft(
        own,
        (_) {},
        within: const Duration(milliseconds: 200),
      );

      expect(text, isNull);
    });
  });

  group('giving a draft back', () {
    test('Ctrl-G is typed until codex takes it: the keys of its first second '
        'pass', () async {
      final typed = <String>[];
      final given = await giveCodexDraft(own, draft, (keys) {
        typed.add(keys);
        if (typed.length < 3) return;
        File(file).writeAsStringSync('');
        Process.runSync(
          '/bin/sh',
          [script, file],
          environment: {'SAQLUME_DRAFTS': own},
        );
      }, within: const Duration(seconds: 1));

      expect(given, isTrue);
      expect(typed, List.filled(3, codexEditorKey));
      expect(File(file).readAsStringSync(), draft);
      expect(codexDraftGiven(own), isTrue);
    });

    test("not taken, it is withdrawn: a Ctrl-G of the owner's later is the "
        "owner's", () async {
      final typed = <String>[];
      final given = await giveCodexDraft(
        own,
        draft,
        typed.add,
        within: const Duration(milliseconds: 300),
      );

      expect(given, isFalse);
      expect(typed, List.filled(3, codexEditorKey));
      expect(codexDraftGiven(own), isTrue);
    });
  });

  group('the drafts kept over a quit', () {
    const thread = '01a164ad-82ff-7c60-b8ab-944bee4e580a';

    test('are kept by conversation, and forgotten', () {
      final drafts = CodexDrafts('${temporary.path}/codex-drafts');
      expect(drafts.of(thread), isNull);

      drafts.keep(thread, draft);
      expect(drafts.of(thread), draft);

      drafts.drop(thread);
      expect(drafts.of(thread), isNull);
    });

    test('an empty one forgets the last', () {
      final drafts = CodexDrafts('${temporary.path}/codex-drafts')
        ..keep(thread, draft)
        ..keep(thread, ' \n');

      expect(drafts.of(thread), isNull);
    });

    test('a name that is no conversation reaches no path', () {
      final drafts = CodexDrafts('${temporary.path}/codex-drafts')
        ..keep('../escape', draft);

      expect(File('${temporary.path}/escape.txt').existsSync(), isFalse);
      expect(drafts.of('../escape'), isNull);
    });
  });
}
