import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/shell_place.dart';
import 'package:saqlume/console/shell_terminal.dart';
import 'package:xterm2/xterm.dart';

void main() {
  const home = '/Users/owner';

  test('a terminal goes by its folder whole, home written ~', () {
    expect(
      terminalNames([
        (id: 't00000001', folder: '/Users/owner/development/my/saqlume'),
        (id: 't00000002', folder: '/Users/owner/development/my/kokjai/'),
      ], home: home),
      {
        't00000001': '~/development/my/saqlume',
        't00000002': '~/development/my/kokjai',
      },
    );
  });

  test('home is ~ and the root is /', () {
    expect(
      terminalNames([
        (id: 't00000001', folder: home),
        (id: 't00000002', folder: '/'),
        (id: 't00000003', folder: '/Users/owner/Documents'),
        (id: 't00000004', folder: '/Users/ownership'),
      ], home: home),
      {
        't00000001': '~',
        't00000002': '/',
        't00000003': '~/Documents',
        't00000004': '/Users/ownership',
      },
    );
  });

  test('two in one folder are told apart in the order they were opened', () {
    expect(
      terminalNames([
        (id: 't00000001', folder: '/a/saqlume'),
        (id: 't00000002', folder: '/b/tez'),
        (id: 't00000003', folder: '/b/saqlume'),
        (id: 't00000004', folder: home),
        (id: 't00000005', folder: '/a/saqlume'),
        (id: 't00000006', folder: home),
      ], home: home),
      {
        't00000001': '/a/saqlume',
        't00000002': '/b/tez',
        't00000003': '/b/saqlume',
        't00000004': '~',
        't00000005': '/a/saqlume 2',
        't00000006': '~ 2',
      },
    );
  });

  test('a new id is a terminal id, and none of those taken', () {
    final taken = <String>{};
    for (var i = 0; i < 200; i++) {
      final id = ShellTerminal.newId(taken);
      expect(isTerminalId(id), isTrue, reason: id);
      expect(taken.add(id), isTrue, reason: id);
    }
  });

  group('codex shows its composer', () {
    /// A terminal of 80 by 12 that drew [lines], one per row.
    Terminal drawn(List<String> lines, {bool alt = false}) {
      final terminal = Terminal()..resize(80, 12);
      if (alt) terminal.write('\x1b[?1049h');
      terminal.write(lines.join('\r\n'));
      return terminal;
    }

    test('codex 0.163 at its start, empty or with a line', () {
      const start = [
        '  >_ OpenAI Codex (v0.163.0)',
        '     ~/development/my/saqlume',
        '',
        '› Ask Codex to do anything',
        '  ? for shortcuts',
      ];
      expect(showsCodexComposer(drawn(start)), isTrue);
      expect(showsCodexComposer(drawn(start, alt: true)), isTrue);
      final empty = drawn(['›', '', '  ? for shortcuts']);
      expect(showsCodexComposer(empty), isTrue);
    });

    test('not its lists, where a key chooses', () {
      expect(
        showsCodexComposer(
          drawn([
            '  Folder access',
            '  Trust this folder? Codex can read, edit, and run files here,',
            '› 1. Trust and continue',
            '  2. Keep current directory',
            '  enter continue · esc cancel',
          ]),
        ),
        isFalse,
      );
      expect(
        showsCodexComposer(
          drawn([
            '  Update available · 0.0.0',
            '› 3. Skip until next version',
            '  enter continue · esc',
          ]),
        ),
        isFalse,
      );
    });

    // Task 411: words for it wait till the question goes, and History says
    // the console asks.
    test('its lists in the composer\'s place are a question of its own; the '
        'composer, its lists over it and its list of agents are not', () {
      for (final question in [
        [
          '  Folder access',
          '  Trust this folder? Codex can read, edit, and run files here,',
          '› 1. Trust and continue',
          '  2. Keep current directory',
          '  enter continue · esc cancel',
        ],
        [
          '  Would you like to run the following command?',
          '  \$ flutter test',
          '› 1. Yes, proceed',
          '  2. No, and tell Codex what to do differently',
        ],
      ]) {
        expect(
          showsCodexQuestion(drawn(question)),
          isTrue,
          reason: '$question',
        );
      }
      expect(
        showsCodexQuestion(
          drawn(['› Ask Codex to do anything', '  ? for shortcuts']),
        ),
        isFalse,
      );
      // Its commands over a composer it still shows.
      expect(
        showsCodexQuestion(
          drawn(['  /model  choose what model', '› /mo', '  ? for shortcuts']),
        ),
        isFalse,
      );
      // A numbered list the agent wrote above the composer.
      expect(
        showsCodexQuestion(drawn(['› 1. Fix the panel', '', '› '])),
        isFalse,
      );
      expect(
        showsCodexQuestion(
          drawn([
            '  Agent command center  Group: Project  g',
            '  › 1. myфф                                 Ready           2m ago',
            '  ? help  esc back  ↑/↓ move  enter open  n new',
          ]),
        ),
        isFalse,
      );
    });

    // Task 518: codex 0.180.0's own pictures of it
    // (`async_questions/snapshots`). One with no ways has no `›` of its own,
    // and the message above read as the composer: what was pasted went into
    // the question as its answer.
    test('a question raised while its turn goes on, by the keys under it', () {
      for (final question in [
        [
          '› Перенеси журнал',
          '',
          '  1 of 2',
          '',
          '  Как назвать таблицу?',
          '',
          '  Type your answer',
          '',
          '  enter submit   ⌃] skip   ⇧→ main prompt',
          '  ⇧← next question',
        ],
        ['  Second', '', '  › 1. Other', '', '  enter submit   ⌃] skip'],
        // The owner's own words under «Other», and the owner's own keys.
        ['  Second', '  › своё слово', '', '  f9 submit   ⌃] skip'],
        // Wrapped in a narrow window.
        [
          '› Перенеси',
          '  Second',
          '  Type your answer',
          '  enter submit',
          '  ⌃] skip',
        ],
      ]) {
        final screen = drawn(question);
        expect(showsCodexQuestion(screen), isTrue, reason: '$question');
        expect(showsCodexComposer(screen), isFalse, reason: '$question');
      }
      // One not raised leaves the composer be, and so do the owner's words.
      final folded = drawn([
        '  1 question  ⇧← to answer',
        '',
        '› Ask Codex to do anything',
        '  ? for shortcuts',
      ]);
      expect(showsCodexQuestion(folded), isFalse);
      expect(showsCodexComposer(folded), isTrue);
      expect(
        showsCodexComposer(
          drawn(['› press submit to skip it', '  ? for help']),
        ),
        isTrue,
      );
    });

    test('not its list of agents, which is codex left', () {
      final list = drawn([
        '  Agent command center  Group: Project  g',
        '   All 2   Needs you 0   Working 0   Ready 2   Inactive 0',
        '      Tasks                                  Status         Updated',
        '  ~/development/my  2',
        '  › ○ myфф                                   Ready           2m ago',
        '    ○ codex                                  Ready           1h ago',
        '',
        '  ? help  esc back  ↑/↓ move  enter open  n new',
      ]);
      expect(showsCodexComposer(list), isFalse);
      expect(showsCodexAgentList(list), isTrue);
      expect(
        showsCodexAgentList(
          drawn(['› Ask Codex to do anything', '  ? for shortcuts']),
        ),
        isFalse,
      );
      // The words alone, in a conversation, are not the list.
      expect(
        showsCodexAgentList(
          drawn(['• Agent command center is codex\'s list', '› ']),
        ),
        isFalse,
      );
    });

    test('words in the composer are a draft, its faint hint is not', () {
      const bold = '\x1b[1m›\x1b[0m';
      expect(
        showsCodexDraft(
          drawn([
            '$bold \x1b[2mAsk Codex to do anything\x1b[0m',
            '',
            '  gpt-6 high · ~/saqlume',
          ]),
        ),
        isFalse,
      );
      expect(
        showsCodexDraft(
          drawn(['$bold fix the panel', '', '  gpt-6 high · ~/saqlume']),
        ),
        isTrue,
      );
      // A line of the draft under a first one that is blank.
      expect(
        showsCodexDraft(drawn([bold, '  then this', '', '  gpt-6 high'])),
        isTrue,
      );
      expect(showsCodexDraft(drawn([bold, '', '  gpt-6 high'])), isFalse);
      // Blank lines of the draft's own over its words, codex's cursor after
      // them (the review of task 518, finding 4); the footer is no draft.
      for (final (words, held) in [('  then this', true), ('', false)]) {
        final screen = drawn([bold, '', '', words, '', '  gpt-6 high'])
          ..write('\x1b[4;12H');
        expect(showsCodexDraft(screen), held, reason: words);
      }
    });

    test('the composer is the last `›` line: a sent message above it is no '
        'draft', () {
      expect(
        showsCodexDraft(
          drawn([
            '› fix the panel',
            '',
            '• Done.',
            '',
            '\x1b[1m›\x1b[0m \x1b[2mAsk Codex to do anything\x1b[0m',
            '',
            '  gpt-6 high',
          ]),
        ),
        isFalse,
      );
    });

    test('an approval hides the composer: a message sent above is neither '
        'the composer nor a draft', () {
      final approval = drawn([
        '› fix the panel',
        '',
        '  Would you like to run the following command?',
        '',
        '› 1. Yes, proceed (y)',
        "  2. No, and tell Codex what to do differently (esc)",
        '',
        '  Press enter to confirm or esc to cancel',
      ]);
      expect(showsCodexComposer(approval), isFalse);
      expect(showsCodexDraft(approval), isFalse);
    });

    test('a list over the composer leaves it the composer, its words a '
        'draft', () {
      // Codex 0.164 on 2026-10-23, the blank rows of a list left out.
      final mentions = drawn([
        '  Mentions',
        '   All Results   Filesystem Only   Plugins',
        '  sc',
        '› Sites           Build and deploy websites            Plugin',
        '  Skill Creator   Create or update a skill             Skill',
        '  enter/tab insert · esc close · ↑/↓ select · ←/→ filter',
        '',
        '› hello @sc',
        '  GPT-6-Astra high · ~/development/my/saqlume · main',
      ]);
      expect(showsCodexComposer(mentions), isTrue);
      expect(showsCodexDraft(mentions), isTrue);
    });

    test('a list is no draft', () {
      expect(
        showsCodexDraft(
          drawn(['  Folder access', '› 1. Trust and continue', '']),
        ),
        isFalse,
      );
    });

    // Task 367: codex 0.178.0 marks its composer `!` for `›` in shell mode.
    test('a composer in shell mode reads the command pasted, and is no '
        'composer for the window\'s own words', () {
      const top = ['  >_ OpenAI Codex (v0.178.0)', '', '  Local  ⌃x b cycle'];
      final shellMode = drawn([...top, '!  echo probe && pwd', '', '  GPT']);
      expect(codexShellLineReads(shellMode, '! echo probe && pwd'), isTrue);
      expect(codexShellLineReads(shellMode, '!echo probe && pwd'), isTrue);
      expect(codexShellLineReads(shellMode, '! echo other'), isFalse);
      expect(codexShellLineReads(shellMode, 'echo probe && pwd'), isFalse);
      expect(showsCodexComposer(shellMode), isFalse);
      expect(showsCodexDraft(shellMode), isFalse);

      // Wrapped, its first line is the command's start.
      final long = 'echo ${'x' * 90}';
      final wrapped = drawn([
        ...top,
        '!  ${long.substring(0, 70)}',
        '   ${long.substring(70)}',
      ]);
      expect(codexShellLineReads(wrapped, '! $long'), isTrue);

      // A message sent above with its `›`, a line of output indented
      // (`git push`'s ` ! [rejected]`), and a composer of `›` below a `!`
      // line read nothing.
      expect(
        codexShellLineReads(
          drawn(['› ! date', '', ' ! [rejected] date']),
          '! date',
        ),
        isFalse,
      );
      expect(
        codexShellLineReads(drawn([...top, '!  date', '› ']), '! date'),
        isFalse,
      );
    });

    // A command typed in shell mode is the owner's words: a periodic run's
    // terminal is not closed over it (the second review of task 391).
    test('a command typed in shell mode is a draft of its own', () {
      const top = ['  >_ OpenAI Codex (v0.178.0)', '', '  Local  ⌃x b cycle'];
      expect(
        showsCodexShellDraft(drawn([...top, '!  echo probe', '', '  GPT'])),
        isTrue,
      );
      expect(
        showsCodexShellDraft(drawn([...top, '!  ', '', '  GPT'])),
        isFalse,
      );
      expect(
        showsCodexShellDraft(drawn([...top, '!  date', '› '])),
        isFalse,
        reason: 'a composer of `›` under it',
      );
      expect(showsCodexShellDraft(drawn(['› hello', '', '  GPT'])), isFalse);
    });

    test('not a shell, nor a composer gone above the screen', () {
      expect(showsCodexComposer(drawn(['owner@mac panel % codex'])), isFalse);
      expect(
        showsCodexComposer(
          drawn([
            '› Ask Codex to do anything',
            for (var i = 0; i < 12; i++) '',
          ]),
        ),
        isFalse,
      );
    });
  });
}
