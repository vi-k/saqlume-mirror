import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/conversation_view.dart';
import 'package:saqlume/console/sent_prompts.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/conversation.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_ansi.dart' show MdAnsiColour, mdAnsiInk;
import 'package:saqlume/markdown/md_doc.dart' show MdFrame;
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/markdown/md_inline.dart' show MdInk;
import 'package:saqlume/shared/app_buttons.dart' show buttonTooltipWait;

import '../markdown/md_grid_helpers.dart';
import '../support/snapshot_fixtures.dart';

/// «сейчас после нажатия на подсказку или после отправки промпта проходим
/// много времени, прежде чем он появится в беседе. делай оптимистичный
/// прогноз - ставь сразу, а потом уже проверяй» (the owner's task 99), and
/// «приглушённым, с пометкой "не дошло"».
void main() {
  final start = DateTime.utc(2026, 12, 5, 10);
  var now = start;
  setUp(() => now = start);
  SentPrompts book() => SentPrompts(clock: () => now);
  const key = 'job aaaaaaaa';

  ConversationEntry prompt(String text, {int seconds = 0}) => ConversationEntry(
    kind: ConversationEntryKind.prompt,
    text: text,
    at: start.add(Duration(seconds: seconds)),
  );

  group('sentText', () {
    // `SessionSummary.answerText`: the lines as written, control
    // characters gone with nothing in their place.
    test('keeps a prompt as the helper keeps it', () {
      expect(
        sentText(' \n  a \t b  \n\n\n  c\x07d\u200b \n\n'),
        '  a \t b  \n\n\n  cd ',
      );
      expect(sentText('one\r\ntwo\rthree'), 'one\ntwo\nthree');
      expect(sentText(' \n \t'), isNull);
    });

    // The helper's `testJoinersStayInAnAnswerAndInALine` and
    // `testJoinersAloneAreNothing`: the two clean alike (task 502).
    test('keeps what joins an emoji or parts Persian letters', () {
      const said =
          'готово \u{1F469}\u{200D}\u{1F4BB} '
          '\u{1F937}\u{200D}\u{2642}\u{FE0F} می\u{200C}روم';
      expect(sentText(said), said);
      expect(sentText('a\u{202E}b\u{200B}c\u{FEFF}'), 'abc');
      expect(sentText('\u{200D}\n \u{200C}\n'), isNull);
      expect(sentText('\u{200D}\nслово\n\u{200C}'), 'слово');
    });

    test('cuts a long one where the helper does, by characters', () {
      final long = '${'é' * (sentLongest - 2)}  👍🏽 tail';
      final cut = sentText(long)!;
      expect(cut, '${'é' * (sentLongest - 2)}…');
      expect(sentText('a' * sentLongest), 'a' * sentLongest);
      expect(sentText('👍🏽' * sentLongest), '👍🏽' * sentLongest);
    });
  });

  group('the book', () {
    test('keeps what was sent, commands too, not nothing', () {
      final sent = book();
      expect(sent.add(key, '  '), isNull);
      final hello = sent.add(key, '\n hello \n world ')!;
      expect(hello.text, ' hello \n world ');
      expect(hello.at, start);
      expect(hello.command, isFalse);
      final rename = sent.add(key, '/rename x')!;
      final ls = sent.add(key, '! ls')!;
      expect(rename.command, isTrue);
      expect(ls.command, isTrue);
      expect(sent.of(key), [hello, rename, ls]);
      expect(sent.of('job other'), isEmpty);
    });

    // «делай команды тоже, без "не дошло"» (the owner, 2026-12-05).
    test('a command is brought by its own words alone, a run one as the '
        'helper keeps it, and brings nothing else', () {
      final sent = book();
      final end = sent.add(key, '/end - это проверка')!;
      final ls = sent.add(key, '! ls -la')!;
      final hello = sent.add(key, 'hello')!;

      // Other words: a prompt brings the oldest prompt, never a command;
      // a command of other words brings nothing.
      sent.confirm(key, [prompt('/clear', seconds: 1)]);
      expect(sent.of(key), [end, ls, hello]);
      sent.confirm(key, [prompt('[Pasted text #1]', seconds: 1)]);
      expect(sent.of(key), [end, ls]);

      sent.confirm(key, [
        prompt('!ls -la', seconds: 2),
        prompt('/end - это проверка', seconds: 2),
      ]);
      expect(sent.of(key), isEmpty);
    });

    // Task 282: Claude Code's hook brings a picture as `[Image #N]`, by a
    // number the window does not know; codex's may bring none.
    test('a prompt sent with pictures is brought by its words, the marks '
        'of the pictures or none', () {
      final sent = book();
      final other = sent.add(key, 'other')!;
      final shots = sent.add(key, withImageLabels('look', 2), images: 2)!;
      expect(shots.text, '[Image #…] [Image #…] look');
      sent.confirm(key, [prompt('[Image #3] [Image #4] look', seconds: 1)]);
      expect(sent.of(key), [other]);

      final again = sent.add(key, withImageLabels('look', 1), images: 1)!;
      sent.confirm(key, [prompt('look', seconds: 2)]);
      expect(sent.of(key), [other], reason: '$again brought by its words');
    });

    test('a command is never said lost: it goes once its time is up, the '
        'agent at work or not', () {
      final sent = book();
      final hello = sent.add(key, 'hello')!;
      final end = sent.add(key, '/clear')!;
      sent.seen(key, atWork: false);
      now = start.add(const Duration(seconds: 29));
      expect(sent.expire(key), isFalse);
      now = start.add(SentPrompts.patience);
      expect(sent.lost(key, end), isFalse);
      expect(sent.lost(key, hello), isTrue);

      // The owner's task 190: at work it goes all the same, its time
      // counted from the sending, not from the end of the turn.
      sent.seen(key, atWork: true);
      expect(sent.lostAt(key, end), start.add(SentPrompts.patience));
      expect(sent.lost(key, hello), isFalse);
      var told = 0;
      sent.addListener(() => told++);
      expect(sent.expire(key), isTrue);
      expect(sent.of(key), [hello]);
      expect(told, 1);
      sent.seen(key, atWork: false);
      expect(
        sent.lostAt(key, sent.add(key, '/model')!),
        start.add(SentPrompts.patience * 2),
      );
      now = start.add(SentPrompts.patience * 2);
      expect(sent.expire(key), isTrue);
      expect(sent.of(key), [hello]);

      // The third review of 2026-12-05: by the time a read began, not when
      // it answered.
      final at = start.add(const Duration(minutes: 1));
      now = at;
      sent.add(key, '/one');
      now = at.add(const Duration(seconds: 2));
      final two = sent.add(key, '/two')!;
      now = at.add(SentPrompts.patience + const Duration(seconds: 3));
      expect(sent.expire(key, by: at.add(SentPrompts.patience)), isTrue);
      expect(sent.of(key), [hello, two]);
    });

    test('a prompt of the same text, no earlier than sent, brings it, each '
        'one', () {
      final sent = book();
      sent.add(key, 'yes');
      now = start.add(const Duration(seconds: 10));
      final second = sent.add(key, 'yes')!;

      // An old «yes» brings none.
      sent.confirm(key, [prompt('yes', seconds: -60)]);
      expect(sent.of(key), hasLength(2));

      sent.confirm(key, [prompt('yes', seconds: 3)]);
      expect(sent.of(key), [second]);
      sent.confirm(key, [
        prompt('yes', seconds: 3),
        prompt('yes', seconds: 12),
      ]);
      expect(sent.of(key), isEmpty);
    });

    test("the helper's cut of a long prompt brings it, and only it", () {
      final sent = book();
      final short = sent.add(key, 'a long…')!;
      final long = 'a long ${'word ' * sentLongest}';
      sent.add(key, long);
      sent.confirm(key, [prompt(sentText(long)!, seconds: 1)]);
      expect(sent.of(key), [short]);
    });

    // The page reads the whole conversation again whenever it grows: the
    // review of 2026-12-05, «одна запись helper снимает две отправки».
    test("one of the helper's prompts brings one sent, however often it is "
        'read', () {
      final sent = book();
      sent.add(key, 'first');
      final second = sent.add(key, 'second')!;
      final said = [prompt('[Pasted text #1]', seconds: 1)];
      sent.confirm(key, said);
      expect(sent.of(key), [second]);
      sent.confirm(key, said);
      sent.confirm(key, [...said, prompt('other', seconds: -100)]);
      expect(sent.of(key), [second]);
      sent.confirm(key, [...said, prompt('second', seconds: 2)]);
      expect(sent.of(key), isEmpty);

      // Sent again, the same words read before bring nothing.
      now = start.add(const Duration(seconds: 3));
      final again = sent.add(key, 'second')!;
      sent.confirm(key, [...said, prompt('second', seconds: 2)]);
      expect(sent.of(key), [again]);
    });

    test("what waits under a row's place goes to its conversation's", () {
      final sent = book();
      final hello = sent.add('session s1', 'hello')!;
      now = start.add(const Duration(seconds: 1));
      final there = sent.add('conversation c', 'there')!;
      var told = 0;
      sent
        ..addListener(() => told++)
        ..move('session s1', 'conversation c');
      expect(sent.of('session s1'), isEmpty);
      expect(sent.of('conversation c'), [hello, there]);
      expect(told, 1);
    });

    // The third review of 2026-12-05: one thread, its own row and its
    // process's, one place; a known thread before its conversation.
    test("codex's place is its thread's, whichever row shows it", () {
      AgentSession codex({String? thread, String? conversation, int? pid}) =>
          AgentSession.fromJson({
            ...agentSessionJson(state: 'idleInferred'),
            'pid': ?pid,
            'thread_id': ?thread,
            'conversation': ?switch (conversation) {
              final key? => {'key': key, 'length': 1},
              null => null,
            },
          });
      expect(sentKeyOf(codex(thread: 't')), 'thread t');
      expect(
        sentKeyOf(codex(thread: 't', conversation: 'codex:t')),
        'thread t',
      );
      expect(sentKeyOf(codex(conversation: 'codex:t')), 'conversation codex:t');
      expect(sentKeyOf(codex()), sentKeyOfRow(codex()));
    });

    test('what the page saw of the turn goes with a move', () {
      final sent = book();
      final hello = sent.add('session s1', 'hello')!;
      sent.seen('session s1', atWork: true);
      now = start.add(const Duration(seconds: 45));
      sent
        ..move('session s1', 'thread t')
        ..seen('thread t', atWork: false);
      expect(
        sent.lostAt('thread t', hello),
        start.add(const Duration(seconds: 45)).add(SentPrompts.patience),
      );
    });

    test('a paste marked by Claude Code brings it', () {
      final sent = book();
      sent.add(key, 'pasted\ntext');
      sent.confirm(key, [
        prompt(
          '<pasted_content id="1">\npasted\ntext\n</pasted_content id="1">',
          seconds: 1,
        ),
      ]);
      expect(sent.of(key), isEmpty);
    });

    test('a prompt of other words brings the oldest sent before it; a '
        "picker's answer and a command none", () {
      final sent = book();
      sent.add(key, 'first');
      now = start.add(const Duration(seconds: 5));
      final second = sent.add(key, 'second')!;

      sent.confirm(key, [
        prompt('! ls', seconds: 1),
        prompt('\x1cWhich? →\x1d that', seconds: 1),
      ]);
      expect(sent.of(key), hasLength(2));

      sent.confirm(key, [prompt('[Pasted text #1] first', seconds: 2)]);
      expect(sent.of(key), [second]);
    });

    test('a prompt sent is lost once the agent has been quiet for the '
        'patience since it was sent or last worked', () {
      final sent = book();
      final hello = sent.add(key, 'hello')!;
      sent.seen(key, atWork: false);
      now = start.add(const Duration(seconds: 29));
      expect(sent.lost(key, hello), isFalse);
      now = start.add(const Duration(seconds: 30));
      expect(sent.lost(key, hello), isTrue);

      // At work it waits whatever the time.
      final later = book();
      now = start;
      final there = later.add(key, 'there')!;
      later.seen(key, atWork: false);
      now = start.add(const Duration(seconds: 29));
      later.seen(key, atWork: true);
      now = start.add(const Duration(minutes: 10));
      expect(later.lost(key, there), isFalse);
      later
        ..seen(key, atWork: true)
        ..seen(key, atWork: false);
      expect(
        later.lostAt(key, there),
        start.add(const Duration(minutes: 10, seconds: 30)),
      );
      expect(later.lost(key, there), isFalse);
      now = start.add(const Duration(minutes: 10, seconds: 30));
      expect(later.lost(key, there), isTrue);

      // Only due, never said, it waits again when the agent is seen at
      // work: the first look at a working agent finds it due (the second
      // review of 2026-12-05).
      later.seen(key, atWork: true);
      expect(later.lost(key, there), isFalse);
      later.seen(key, atWork: false);
      now = start.add(const Duration(minutes: 11));
      expect(later.lost(key, there), isTrue);

      // Said lost by its page, it stays so when the agent goes to work
      // again, until its hook: the review of 2026-12-05.
      later
        ..hold(there)
        ..seen(key, atWork: true);
      expect(later.held(there), isTrue);
      expect(later.lost(key, there), isTrue);
      later.confirm(key, [prompt('there', seconds: 640)]);
      expect(later.of(key), isEmpty);
      expect(later.held(there), isFalse);

      // A command is never held.
      final clear = later.add(key, '/clear')!;
      later.hold(clear);
      expect(later.held(clear), isFalse);
    });

    // The second review of 2026-12-05: the helper dates to the second.
    test("two of the helper's prompts alike, of one second, are two", () {
      final sent = book();
      sent.add(key, 'yes');
      final second = sent.add(key, 'yes')!;
      sent.confirm(key, [prompt('yes', seconds: 0)]);
      expect(sent.of(key), [second]);
      sent.confirm(key, [prompt('yes', seconds: 0), prompt('yes', seconds: 0)]);
      expect(sent.of(key), isEmpty);
    });

    // The second review of 2026-12-05: the 101st went past what drops it.
    test('the oldest past the most goes, said lost or not', () {
      final sent = book();
      final first = sent.add(key, 'first')!;
      sent.hold(first);
      for (var i = 0; i < SentPrompts.most; i++) {
        sent.add(key, 'more $i');
      }
      expect(sent.of(key), hasLength(SentPrompts.most));
      expect(sent.of(key), isNot(contains(first)));
      expect(sent.held(first), isFalse);
    });

    // The second review of 2026-12-05: kept, the helper's prompts read
    // grew while one sent waited.
    // The third review of 2026-12-05, its finding 11: kept past the read,
    // no more than the most.
    test("the book keeps the helper's prompts it went through past the "
        'read, the newest of them', () {
      final sent = book();
      sent.add(key, 'lost');
      final most = SentPrompts.usedMost;
      for (var i = 0; i < most + 10; i++) {
        now = start.add(Duration(seconds: i + 1));
        final mine = sent.add(key, 'p$i')!;
        sent.confirm(key, [
          for (var j = i < 5 ? 0 : i - 4; j <= i; j++)
            prompt('p$j', seconds: j + 1),
        ]);
        expect(sent.of(key), isNot(contains(mine)));
      }
      expect(sent.usedOf(key), hasLength(most));
      expect(
        sent.usedOf(key).keys.map((each) => each.text),
        contains('p${most + 9}'),
      );
      expect(
        sent.usedOf(key).keys.map((each) => each.text),
        isNot(contains('p9')),
      );
    });

    // The fourth review of 2026-12-06, its finding 6: past the most, one let
    // go brought a prompt sent again.
    test("the helper's prompts let go past the most bring nothing again, "
        'of one second or not', () {
      final long = book();
      final waiting = long.add(key, 'still waiting')!;
      final history = <ConversationEntry>[];
      for (var i = 1; i <= SentPrompts.usedMost + 1; i++) {
        now = start.add(Duration(seconds: 10 * i));
        long.add(key, 'delivered $i');
        history.add(prompt('delivered $i', seconds: 10 * i));
        long.confirm(key, history);
      }
      expect(long.of(key), [waiting]);
      long.confirm(key, history);
      expect(long.of(key), [waiting]);

      now = start;
      final alike = book();
      final hooks = [
        for (var i = 0; i <= SentPrompts.usedMost; i++) prompt('h$i'),
      ];
      alike.confirm(key, hooks);
      final fresh = alike.add(key, 'new')!;
      alike.confirm(key, hooks);
      expect(alike.of(key), [fresh]);
    });

    // The fourth review of 2026-12-06, its finding 7: every key's kept for
    // good.
    test("the book lets go of the helper's prompts no read takes, of every "
        'key, keeping them while one older waits under any', () {
      final sent = book();
      sent.confirm('job one', [prompt('a')]);
      expect(sent.usedOf('job one'), hasLength(1));
      // Waiting under a row's key: a move may bring it to any key.
      final row = sent.add('a row', 'b')!;
      now = start.add(const Duration(minutes: 1));
      sent.confirm('job two', [prompt('c', seconds: 60)]);
      expect(sent.usedOf('job one'), hasLength(1));
      expect(sent.usedOf('job two'), hasLength(1));

      sent.drop('a row', row);
      now = start.add(const Duration(minutes: 2));
      sent.confirm('job two', [prompt('c', seconds: 60)]);
      expect(sent.usedOf('job one'), isEmpty);
      expect(sent.usedOf('job two'), isEmpty);
    });

    // The fifth review of 2026-12-06, its finding 8 and mutant M8.
    test('forgetting a key leaves nothing of it', () {
      final sent = book();
      sent.confirm(key, [prompt('old')]);
      final lost = sent.add(key, 'lost')!;
      sent.hold(lost);
      expect(sent.held(lost), isTrue);
      sent.forget(key);
      expect(sent.of(key), isEmpty);
      expect(sent.held(lost), isFalse);
      expect(sent.usedOf(key), isEmpty);
    });

    // The fourth review of 2026-12-06, its mutant M4.
    // Task 347: «продолжи», queued by Claude Code at its limit long
    // before, came after a prompt with a picture that never got there, and
    // brought it: it showed sent, its words lost.
    test('a prompt of other words that cannot be the one sent brings none: '
        'it stays to be said lost', () {
      final sent = book();
      final shot = sent.add(
        key,
        withImageLabels('при этом кнопка неактивная, смотри снимок', 1),
        images: 1,
      )!;
      sent.confirm(key, [prompt('продолжи', seconds: 81)]);
      expect(sent.of(key), [shot]);
      expect(sent.cameAs(shot.entry), isNull);

      now = start.add(const Duration(seconds: 120));
      sent.seen(key, atWork: false);
      expect(sent.lost(key, shot), isTrue);
    });

    test('a prompt of other words that holds the words sent brings it: a '
        'draft stood before them or after, its spaces its own', () {
      final sent = book();
      final first = sent.add(key, 'look at\nthe button')!;
      sent.confirm(key, [
        prompt('as I said:  look at the   button', seconds: 1),
      ]);
      expect(sent.of(key), isEmpty);
      expect(sent.cameAs(first.entry), isNotNull);

      final second = sent.add(key, withImageLabels('this one', 1), images: 1)!;
      sent.confirm(key, [prompt('[Image #2] this one, and more', seconds: 2)]);
      expect(sent.of(key), isEmpty);
      expect(sent.cameAs(second.entry), isNotNull);
    });

    // The first review of task 347: a short answer is found inside
    // another's word, «да» in «задача».
    test('a prompt of other words holds the words sent only as words, not '
        'inside its own', () {
      final sent = book();
      final yes = sent.add(key, 'да')!;
      sent.confirm(key, [prompt('проверь, что задача закрыта', seconds: 1)]);
      expect(sent.of(key), [yes]);

      sent.confirm(key, [prompt('ну, да.', seconds: 2)]);
      expect(sent.of(key), isEmpty);
    });

    // Task 587: a file's name dragged from Finder has its letter and the
    // mark over it apart, and Claude Code keeps the two as one character:
    // the page showed the one prompt twice.
    test('a prompt whose letters have their marks apart is brought by the '
        'same with them composed, and shown as it was sent', () {
      const apart =
          '/Users/user/Downloads/Pravoslavnyi\u0306_sobesi\u0361ednik.pdf\n'
          '/Users/user/Downloads/Мои\u0306 е\u0308ж.pdf';
      const composed =
          '/Users/user/Downloads/Pravoslavny\u012d_sobesi\u0361ednik.pdf\n'
          '/Users/user/Downloads/Мо\u0439 \u0451ж.pdf';
      final sent = book();
      final other = sent.add(key, 'other')!;
      final file = sent.add(key, apart)!;
      expect(file.text, apart);
      final came = prompt(composed, seconds: 4);
      sent.confirm(key, [came]);
      expect(sent.of(key), [other]);
      expect(sent.cameAs(file.entry), same(came));

      final back = sent.add(key, composed)!;
      sent.confirm(key, [came, prompt(apart, seconds: 5)]);
      expect(sent.of(key), [other], reason: '$back brought the other way');
    });

    test('letters with their marks apart are told in a draft, beside a '
        'picture and in a cut prompt too', () {
      final sent = book();
      sent.add(key, 'Мои\u0306 файл');
      sent.confirm(key, [prompt('вот: Мо\u0439 файл', seconds: 1)]);
      expect(sent.of(key), isEmpty);

      sent.add(key, withImageLabels('Мои\u0306 файл', 1), images: 1);
      sent.confirm(key, [prompt('[Image #3] Мо\u0439 файл', seconds: 2)]);
      expect(sent.of(key), isEmpty);

      sent.add(key, 'и\u0306' * (sentLongest + 5));
      sent.confirm(key, [
        prompt('${'\u0439' * (sentLongest - 100)}…', seconds: 3),
      ]);
      expect(sent.of(key), isEmpty);
    });

    test('a prompt dropped gives its prompt of other words only to one it '
        'can be', () {
      final sent = book();
      final first = sent.add(key, 'first words')!;
      now = start.add(const Duration(seconds: 10));
      final second = sent.add(key, 'second words')!;
      final came = prompt('a draft, second words', seconds: 11);
      sent.confirm(key, [came]);
      expect(sent.cameAs(second.entry), same(came));
      sent.drop(key, second);
      expect(sent.cameAs(first.entry), isNull);
      expect(sent.of(key), [first]);
    });

    test('a prompt of other words that brings a sent one is told as what '
        'it came as', () {
      final sent = book();
      final long = sent.add(key, 'a text pasted')!;
      final paste = prompt('[Pasted text #1]', seconds: 1);
      sent.confirm(key, [paste]);
      expect(sent.of(key), isEmpty);
      expect(sent.cameAs(long.entry), same(paste));
    });

    test('a conversation read empty and then whole again brings nothing '
        'twice', () {
      final sent = book();
      sent.add(key, 'one');
      sent.confirm(key, [prompt('one', seconds: 1)]);
      expect(sent.of(key), isEmpty);
      now = start.add(const Duration(seconds: 2));
      final again = sent.add(key, 'one')!;
      sent.confirm(key, const []);
      sent.confirm(key, [prompt('one', seconds: 1)]);
      expect(sent.of(key), [again]);
      sent.confirm(key, [prompt('one', seconds: 1), prompt('one', seconds: 3)]);
      expect(sent.of(key), isEmpty);
    });

    // The second review of 2026-12-05: the helper cuts a paste with its
    // marks, and the window takes them off trimmed.
    // The third review of 2026-12-05: the window reads a paste with its
    // marks off and trimmed, not as the helper keeps it.
    test('a marked paste brings its own as the window reads it, cut with '
        'its marks or indented', () {
      List<ConversationEntry> read(List<(String, int)> prompts) =>
          conversationEntriesFromJson({
            'entries': [
              for (final (text, seconds) in prompts)
                {
                  'kind': 'prompt',
                  'text': sentText(text),
                  'at': start.add(Duration(seconds: seconds)).toIso8601String(),
                },
            ],
          });
      final sent = book();
      final older = sent.add(key, 'older')!;
      now = start.add(const Duration(seconds: 1));
      sent.add(key, '  indented\n  more');
      final indented = (
        '<pasted_content id="2">\n  indented\n  more\n</pasted_content id="2">',
        1,
      );
      sent.confirm(key, read([indented]));
      expect(sent.of(key), [older]);

      // Not too long itself, cut with its marks where spaces were: the
      // helper's cut a good few characters shorter.
      now = start.add(const Duration(seconds: 2));
      final long = '${'x' * (sentLongest - 60)}${' ' * 40}${'y' * 20}';
      expect(sentText(long), long);
      sent.add(key, long);
      final cut = (
        '<pasted_content id="3">\n$long\n</pasted_content id="3">',
        2,
      );
      expect(read([cut]).single.text.length, lessThan(sentLongest - 30));
      sent.confirm(key, read([indented, cut]));
      expect(sent.of(key), [older]);
    });

    // The review of 2026-12-05: with one waiting, the fallback hid a
    // broken match.
    test('the same words bring their own of several waiting, a paste '
        'marked, and dated a little before it was sent', () {
      final sent = book();
      final first = sent.add(key, 'first')!;
      now = start.add(const Duration(seconds: 10));
      sent.add(key, 'pasted\ntext');
      now = start.add(const Duration(seconds: 20));
      final third = sent.add(key, 'third')!;
      sent.confirm(key, [
        prompt(
          '<pasted_content id="1">\npasted\ntext\n</pasted_content id="1">',
          seconds: 9,
        ),
      ]);
      expect(sent.of(key), [first, third]);
    });

    // Task 205: «#256 задачу принимаю» got to the session, and stayed red
    // in the conversation: sent twice, it seems, the first going nowhere,
    // and the one that came brought the oldest.
    test('of the same words sent twice, a prompt brings the one sent '
        'nearest to it: the first, lost, stays', () {
      final sent = book();
      const words = '#256 задачу принимаю';
      final first = sent.add(key, words)!;
      now = start.add(const Duration(seconds: 40));
      final second = sent.add(key, words)!;
      final came = prompt(words, seconds: 41);
      sent.confirm(key, [came]);
      expect(sent.of(key), [first]);
      expect(sent.cameAs(second.entry), same(came));
      expect(sent.cameAs(first.entry), isNull);
    });

    test('of other words, a prompt brings the one sent nearest to it too', () {
      final sent = book();
      final first = sent.add(key, 'first')!;
      now = start.add(const Duration(seconds: 40));
      sent.add(key, 'a text pasted');
      sent.confirm(key, [prompt('[Pasted text #1]', seconds: 41)]);
      expect(sent.of(key), [first]);
    });

    test('two sent a moment apart: the prompt dated nearer the first brings '
        'it; two come at the end of a turn bring each their own', () {
      ConversationEntry at(String text, int milliseconds) => ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text: text,
        at: start.add(Duration(milliseconds: milliseconds)),
      );
      final sent = book();
      final first = sent.add(key, 'yes')!;
      now = start.add(const Duration(milliseconds: 300));
      final second = sent.add(key, 'yes')!;
      sent.confirm(key, [at('yes', 100)]);
      expect(sent.of(key), [second]);
      expect(sent.cameAs(first.entry), isNotNull);

      // Claude Code keeps what is sent in a turn for its end, and dates
      // both then: the newest brings the newest, the two do not cross.
      final later = book();
      now = start;
      final one = later.add(key, 'go on')!;
      now = start.add(const Duration(seconds: 20));
      final two = later.add(key, 'go on')!;
      final cameOne = at('go on', 60000);
      final cameTwo = at('go on', 60100);
      later.confirm(key, [cameOne, cameTwo]);
      expect(later.of(key), isEmpty);
      expect(later.cameAs(one.entry), same(cameOne));
      expect(later.cameAs(two.entry), same(cameTwo));
    });

    // Task 205: «нигде нет информации, какая»: the window wrote nothing of
    // what became of a prompt it sent.
    test('the journal says what became of each prompt sent, by its print '
        'and never its words', () {
      final lines = <String>[];
      final sent = SentPrompts(clock: () => now, note: lines.add);
      final hello = sent.add(key, 'hello there')!;
      final bye = sent.add(key, 'bye')!;
      sent.drop(key, bye);
      sent.seen(key, atWork: false);
      now = start.add(const Duration(seconds: 31));
      sent
        ..hold(hello)
        ..hold(hello);
      now = start.add(const Duration(seconds: 33));
      sent.confirm(key, [prompt('hello there', seconds: 32)]);
      sent.add(key, '/clear');
      sent.expire(key, by: now.add(SentPrompts.patience));
      sent.move(key, 'job bbbbbbbb');
      sent.add(key, 'one more');
      sent.move(key, 'job bbbbbbbb');

      final hi = wordPrint('hello there');
      expect(hi, matches(RegExp(r'^#[0-9a-f]{8}/11$')));
      expect(lines, [
        'sent $key: $hi waits',
        'sent $key: ${wordPrint('bye')} waits',
        'sent $key: ${wordPrint('bye')} taken back',
        'sent $key: $hi said lost after 31.0 s',
        'sent $key: $hi came in 32.0 s',
        'sent $key: ${wordPrint('/clear')} waits, a command',
        'sent $key: ${wordPrint('/clear')} let go, a command not brought',
        'sent $key: ${wordPrint('one more')} waits',
        'sent $key: 1 moved to job bbbbbbbb',
      ]);
      for (final words in ['hello', 'bye', 'clear', 'one more']) {
        expect(lines.join('\n'), isNot(contains(words)));
      }
    });

    // The third review of task 205: a hook given to another read in the
    // journal as two copies come.
    test('the journal says a hook given to another when the one it brought '
        'is dropped, and that one came once', () {
      final lines = <String>[];
      final sent = SentPrompts(clock: () => now, note: lines.add);
      final first = sent.add(key, 'repeat')!;
      now = start.add(const Duration(seconds: 10));
      final second = sent.add(key, 'repeat')!;
      final came = prompt('repeat', seconds: 11);
      sent.confirm(key, [came]);
      expect(sent.cameAs(second.entry), same(came));
      sent.drop(key, second);
      expect(sent.cameAs(first.entry), same(came));
      expect(sent.of(key), isEmpty);

      final print = wordPrint('repeat');
      expect(lines.skip(2), [
        'sent $key: $print came in 1.0 s',
        'sent $key: $print taken back, its prompt to $print',
        'sent $key: $print came in by one taken back, 11.0 s',
      ]);
      expect(
        lines.where(
          (line) =>
              line.contains(' came in ') && !line.contains('by one taken back'),
        ),
        hasLength(1),
      );
    });

    test('drop takes it back, and keeps no more than the most', () {
      final sent = book();
      final hello = sent.add(key, 'hello')!;
      sent.drop(key, hello);
      expect(sent.of(key), isEmpty);
      for (var i = 0; i < SentPrompts.most + 3; i++) {
        sent.add(key, 'p$i');
      }
      expect(sent.of(key), hasLength(SentPrompts.most));
      expect(sent.of(key).first.text, 'p3');
    });
  });

  // Task 405: what the window sent shows its pictures at once, and keeps
  // them at the helper's prompt till the helper has its own.
  group('the pictures', () {
    const red = '/w/prompt-paste/red.png';

    test('show at once, and stay at a prompt brought with none', () {
      final sent = book();
      final shown = sent.add(key, '[Image #1] вот', images: 1, pictures: [red]);
      expect(shown!.entry.pictures, [red]);
      now = start.add(const Duration(seconds: 1));
      final came = prompt('[Image #1] вот', seconds: 1);
      sent.confirm(key, [came]);
      expect(sent.of(key), isEmpty);
      expect(sent.picturesOf(key, came), [red]);
      expect(
        sent.picturesOf(key, prompt('[Image #1] вот', seconds: 2)),
        isEmpty,
        reason: 'another prompt of the same words is not it',
      );
    });

    test("go once the helper's prompt brings its own", () {
      final sent = book();
      sent.add(key, '[Image #1] вот', images: 1, pictures: [red]);
      final came = prompt('[Image #1] вот').withPictures(['/h/1.png']);
      sent.confirm(key, [came]);
      expect(sent.picturesOf(key, came), isEmpty);
    });

    test("a prompt given its pictures later brings no second sent of its "
        "words", () {
      final sent = book();
      sent.add(key, 'вот', images: 1, pictures: [red]);
      final came = prompt('вот');
      sent.confirm(key, [came]);
      now = start.add(const Duration(seconds: 5));
      final again = sent.add(key, 'вот');
      // codex's pictures came to it: the same prompt, read again.
      sent.confirm(key, [
        came.withPictures(['/h/1.png']),
      ]);
      expect(sent.of(key), [again]);
    });

    test('a key forgotten forgets them', () {
      final sent = book();
      sent.add(key, 'вот', images: 1, pictures: [red]);
      final came = prompt('вот');
      sent.confirm(key, [came]);
      sent.forget(key);
      expect(sent.picturesOf(key, came), isEmpty);
    });
  });

  group('the page', () {
    test('a prompt sent is quiet, one lost has its mark red and says so '
        'where its time stands', () {
      final said = prompt('hello');
      final waiting = prompt('waiting', seconds: 1);
      final lost = prompt('lost', seconds: 2);
      final page = conversationPage(
        [said, waiting, lost],
        time: (_) => '10:00',
        sent: Set.identity()..addAll([waiting, lost]),
        lost: Set.identity()..add(lost),
        lostAside: 'не дошло',
      );
      final [one, two, three] = page.frames;
      expect(one.ink, MdInk.said);
      expect(one.markInk, 0);
      expect(one.aside, '10:00');
      expect(two.ink, MdInk.said | MdInk.quiet);
      expect(two.markInk, 0);
      expect(two.aside, '10:00');
      expect(three.ink, MdInk.said | MdInk.quiet);
      expect(
        three.markInk,
        mdAnsiInk((foreground: 1, background: MdAnsiColour.none, flags: 0)),
      );
      expect(three.aside, 'не дошло');
    });
  });

  group('History', () {
    final links = ConsoleLinks(
      opener: const _Opener(),
      home: '/tmp',
      hostNames: const {},
      note: (_) {},
    );
    AgentSession row({
      String state = 'idleInferred',
      int length = 1,
      String? askingSince,
    }) => AgentSession.fromJson({
      ...agentSessionJson(state: state, askingSince: askingSince),
      'job_id': 'aaaaaaaa',
      'conversation': {'key': 'claude:sent-$length', 'length': length},
    });

    Future<void> show(
      WidgetTester tester,
      SentPrompts sent,
      AgentSession of,
      List<ConversationEntry> said,
    ) => tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: ConversationView(
            session: of,
            read: (_) async => said,
            links: links,
            sent: sent,
          ),
        ),
      ),
    );

    String text(WidgetTester tester) =>
        tester.widget<MdGridView>(find.byType(MdGridView)).text;

    testWidgets('shows a prompt sent at once, and the helper\'s in its place '
        'once read', (tester) async {
      final sent = SentPrompts(clock: () => now);
      final first = [prompt('hello')];
      final of = row();
      expect(sentKeyOf(of), key);
      await show(tester, sent, of, first);
      await tester.pump();
      expect(text(tester), isNot(contains('again')));

      now = start.add(const Duration(seconds: 5));
      sent.add(key, 'again');
      await tester.pump();
      expect(text(tester), contains('again'));
      final frames = tester.widget<MdGridView>(find.byType(MdGridView)).frames;
      expect(frames.last.ink, MdInk.said | MdInk.quiet);

      // The helper brings it: the same words, the helper's own.
      await show(tester, sent, row(length: 2), [
        ...first,
        prompt('again', seconds: 7),
      ]);
      await tester.pump();
      await tester.pump();
      expect(sent.of(key), isEmpty);
      expect('again'.allMatches(text(tester)), hasLength(1));
      final after = tester.widget<MdGridView>(find.byType(MdGridView)).frames;
      expect(after.last.ink, MdInk.said);
    });

    // Task 405: «отправленное из поля Беседы — слова тихие, картинки сразу
    // над ними, обычной яркости; приход записи helper ничего не сдвигает».
    testWidgets("shows a prompt's pictures at once, and keeps them when the "
        'helper brings it with none', (tester) async {
      final folder = Directory.systemTemp.createTempSync('pictures-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final red = '${folder.path}/red.png';
      File(red).writeAsBytesSync(_png);
      final sent = SentPrompts(clock: () => now);
      final first = [prompt('hello')];
      await show(tester, sent, row(), first);
      await tester.pump();
      now = start.add(const Duration(seconds: 5));
      sent.add(key, '[Image #1] вот', images: 1, pictures: [red]);
      await tester.pump();
      await tester.pump();
      List<MdFrame> frames() =>
          tester.widget<MdGridView>(find.byType(MdGridView)).frames;
      final room = frames().last.room;
      expect(room, greaterThan(0));

      await show(tester, sent, row(length: 2), [
        ...first,
        prompt('[Image #1] вот', seconds: 6),
      ]);
      await tester.pump();
      await tester.pump();
      expect(sent.of(key), isEmpty);
      expect(frames().last.room, room);
      expect(frames().last.ink, MdInk.said);
    });

    // The first review of 2026-12-05, its finding 6: the reader on a sent
    // prompt was carried to the agent's answer when its hook came.
    testWidgets('a reader on a prompt sent stays on it as its hook brings it '
        'under an answer', (tester) async {
      final sent = SentPrompts(clock: () => now);
      final first = [prompt('hello')];
      final answer = ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'agent words',
        at: start.add(const Duration(seconds: 6)),
      );
      await show(tester, sent, row(), first);
      await tester.pump();
      now = start.add(const Duration(seconds: 5, milliseconds: 400));
      sent.add(key, 'sent again');
      await show(tester, sent, row(length: 2), [...first, answer]);
      await tester.pump();
      await tester.pump();
      final before = text(tester);
      expect(before.indexOf('agent'), lessThan(before.indexOf('sent again')));
      final source = before.indexOf('again');

      // The helper dates the prompt to the second it was sent: above the
      // answer, and not quite the sent one's time.
      await show(tester, sent, row(length: 3), [
        ...first,
        prompt('sent again', seconds: 5),
        answer,
      ]);
      await tester.pump();
      await tester.pump();
      expect(sent.of(key), isEmpty);
      final grid = tester.widget<MdGridView>(find.byType(MdGridView));
      expect(
        grid.text.indexOf('sent again'),
        lessThan(grid.text.indexOf('agent')),
      );
      expect(grid.text.substring(grid.moved!(source)), startsWith('again'));
    });

    // The fourth review of 2026-12-06, its finding 4: two prompts of the
    // helper's alike, of one second, carried both readers to the first.
    testWidgets('readers on two prompts sent alike stay each on its own as '
        'their hooks bring them', (tester) async {
      final sent = SentPrompts(clock: () => now);
      final first = [prompt('hello')];
      final answer = ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'answer',
        at: start.add(const Duration(seconds: 6)),
      );
      await show(tester, sent, row(), first);
      await tester.pump();
      now = start.add(const Duration(seconds: 5, milliseconds: 100));
      sent.add(key, 'same words');
      now = start.add(const Duration(seconds: 5, milliseconds: 800));
      sent.add(key, 'same words');
      await show(tester, sent, row(length: 2), [...first, answer]);
      await tester.pump();
      await tester.pump();
      final before = 'same words'.allMatches(text(tester)).toList();
      expect(before, hasLength(2));

      await show(tester, sent, row(length: 3), [
        ...first,
        answer,
        prompt('same words', seconds: 5),
        ConversationEntry(
          kind: ConversationEntryKind.answer,
          text: 'agent writes',
          at: start.add(const Duration(seconds: 5)),
        ),
        prompt('same words', seconds: 5),
      ]);
      await tester.pump();
      await tester.pump();
      expect(sent.of(key), isEmpty);
      final grid = tester.widget<MdGridView>(find.byType(MdGridView));
      final after = 'same words'.allMatches(grid.text).toList();
      expect(after, hasLength(2));
      expect(
        [for (final match in before) grid.moved!(match.start)],
        [for (final match in after) match.start],
      );
    });

    // The fourth review of 2026-12-06, its finding 3: back from a filter,
    // the place kept on a sent prompt was lost.
    testWidgets('a page opened again at a place on a prompt sent finds it '
        'where its hook brought it', (tester) async {
      final sent = SentPrompts(clock: () => now);
      final told = <int?>[];
      var length = 2;
      final hello = prompt('hello');
      final answer = ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'answer',
        at: start.add(const Duration(seconds: 6)),
      );
      var said = [hello, answer];
      Future<void> page(HistoryFilter filter, int? place) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(
              child: ConversationView(
                key: ValueKey(filter),
                session: AgentSession.fromJson({
                  ...agentSessionJson(state: 'idleInferred'),
                  'job_id': 'aaaaaaaa',
                  'conversation': {'key': 'claude:kept', 'length': length},
                }),
                read: (_) async => said,
                filter: filter,
                links: links,
                sent: sent,
                place: place,
                onPlace: told.add,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
      }

      await page(HistoryFilter.all, null);
      now = start.add(const Duration(seconds: 5, milliseconds: 500));
      final words = [for (var n = 0; n < 90; n++) 'kept line $n'].join('\n');
      final mine = sent.add(key, words)!;
      await tester.pump();
      final scroll = tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byType(MdGridView),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      scroll.jumpTo(scroll.maxScrollExtent / 2);
      await tester.pump();
      await tester.pump();
      final place = told.last!;
      final line = text(tester).substring(place).split('\n').first;
      expect(line, startsWith('kept line'));

      length++;
      said = [
        hello,
        answer,
        ConversationEntry(
          kind: ConversationEntryKind.answer,
          text: 'in between',
          at: start.add(const Duration(seconds: 5)),
        ),
        prompt(words, seconds: 5),
      ];
      await page(HistoryFilter.prompts, null);
      expect(sent.of(key), isEmpty);
      expect(sent.cameAs(mine.entry), isNotNull);

      await page(HistoryFilter.all, place);
      await tester.pumpAndSettle();
      final top = mdGridUnder(tester, find.byType(MdGridView)).topSource!;
      expect(text(tester).substring(top).split('\n').first, line);
    });

    testWidgets('says a prompt sent did not get there once the agent has '
        'been quiet for the patience', (tester) async {
      final sent = SentPrompts(clock: () => now);
      final of = row();
      await show(tester, sent, of, [prompt('hello')]);
      await tester.pump();
      sent.add(key, 'lost one');
      await tester.pump();
      expect(find.text('не дошло', findRichText: true), findsNothing);
      String asides() => tester
          .widget<MdGridView>(find.byType(MdGridView))
          .frames
          .map((frame) => frame.aside)
          .join(',');
      expect(asides(), isNot(contains('не дошло')));

      now = start.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      expect(asides(), contains('не дошло'));
    });

    // «стрелка у сообщения красная, т.е. есть какая-то ошибка. но нигде нет
    // информации, какая» (the owner, task 205; task 314).
    testWidgets('says under the pointer at the red mark of a prompt that did '
        'not get there what is known of it, and nothing at another\'s', (
      tester,
    ) async {
      final sent = SentPrompts(clock: () => now);
      await show(tester, sent, row(), [prompt('hello')]);
      await tester.pump();
      sent.add(key, 'lost one');
      now = start.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      await tester.pump();
      final words = await AppLocalizations.delegate.load(const Locale('ru'));
      final tip = words.conversationPromptLostTip(
        SentPrompts.patience.inSeconds,
      );
      expect(tip, contains('30 с'));

      // The middle of the mark on the first line of the prompt of [said].
      Offset markOf(String said) {
        final grid = mdGridUnder(tester, find.byType(MdGridView));
        final layout = grid.mdLayout!;
        final cell = grid.cellSize;
        for (var index = 0; index < layout.lineCount; index++) {
          final line = layout.line(index);
          if (!line.text.contains(said)) continue;
          expect(line.text[0], '❯');
          return grid.localToGlobal(
            Offset(
              grid.left -
                  grid.sidewaysOf(line.node) +
                  (line.columns[0] + 0.5) * cell.width,
              (index + 0.5) * cell.height - grid.viewTop,
            ),
          );
        }
        throw StateError('No line of $said');
      }

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 1));
      addTearDown(mouse.removePointer);
      await tester.pump();

      await mouse.moveTo(markOf('hello'));
      await tester.pump(buttonTooltipWait * 2);
      await tester.pump();
      expect(find.text(tip), findsNothing, reason: 'a prompt that came');

      await mouse.moveTo(markOf('lost one'));
      await tester.pump(buttonTooltipWait * 2);
      await tester.pump();
      expect(find.text(tip), findsOneWidget);
      // The page under it still takes the presses there.
      expect(
        tester
            .hitTestOnBinding(markOf('lost one'))
            .path
            .any((entry) => entry.target is RenderMdGrid),
        isTrue,
      );

      await mouse.moveTo(markOf('hello'));
      await tester.pumpAndSettle();
      expect(find.text(tip), findsNothing);
    });

    testWidgets('shows a command sent at once and lets it go quietly once '
        'the agent has been quiet for the patience', (tester) async {
      final sent = SentPrompts(clock: () => now);
      await show(tester, sent, row(), [prompt('hello')]);
      await tester.pump();
      sent.add(key, '/clear');
      await tester.pump();
      expect(text(tester), contains('/clear'));

      now = start.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      await tester.pump();
      expect(sent.of(key), isEmpty);
      expect(text(tester), isNot(contains('/clear')));
      final asides = tester
          .widget<MdGridView>(find.byType(MdGridView))
          .frames
          .map((frame) => frame.aside);
      expect(asides, isNot(contains('не дошло')));
    });

    testWidgets('lets go of a command due while the page was away', (
      tester,
    ) async {
      final sent = SentPrompts(clock: () => now);
      sent.add(key, '/clear');
      now = start.add(SentPrompts.patience + const Duration(minutes: 1));
      await show(tester, sent, row(), [prompt('hello')]);
      await tester.pump();
      await tester.pump(Duration.zero);
      await tester.pump();
      expect(sent.of(key), isEmpty);
      expect(text(tester), isNot(contains('/clear')));
    });

    String asides(WidgetTester tester) => tester
        .widget<MdGridView>(find.byType(MdGridView))
        .frames
        .map((frame) => frame.aside)
        .join(',');

    // The owner's task 190: Claude Code runs its own command at once, the
    // agent in its turn too.
    testWidgets('lets a command go once its time is up while the agent '
        'works, and keeps a prompt', (tester) async {
      final sent = SentPrompts(clock: () => now);
      await show(tester, sent, row(state: 'working'), [prompt('hello')]);
      await tester.pump();
      sent.add(key, '/rename epic');
      sent.add(key, 'later');
      await tester.pump();
      expect(text(tester), contains('/rename epic'));

      now = start.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(sent.of(key).map((each) => each.text), ['later']);
      expect(text(tester), isNot(contains('/rename epic')));
      expect(asides(tester), isNot(contains('не дошло')));
    });

    // The review of 2026-12-05: an agent asking leave to go on is in its
    // turn, and Claude Code keeps the prompt for its end.
    testWidgets('a prompt sent waits while the agent asks leave', (
      tester,
    ) async {
      final sent = SentPrompts(clock: () => now);
      await show(tester, sent, row(state: 'waitingPermission'), [
        prompt('hello'),
      ]);
      await tester.pump();
      sent.add(key, 'later');
      now = start.add(SentPrompts.patience * 3);
      await tester.pump(SentPrompts.patience * 3);
      expect(asides(tester), isNot(contains('не дошло')));

      // Its quiet is counted from the end of the turn.
      await show(tester, sent, row(), [prompt('hello')]);
      await tester.pump(SentPrompts.patience - const Duration(seconds: 1));
      now = now.add(SentPrompts.patience - const Duration(seconds: 1));
      await tester.pump();
      expect(asides(tester), isNot(contains('не дошло')));
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(asides(tester), contains('не дошло'));
    });

    testWidgets('reads the conversation again before it says a prompt did '
        'not get there', (tester) async {
      final sent = SentPrompts(clock: () => now);
      var said = [prompt('hello')];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: ConversationView(
              session: row(),
              read: (_) async => said,
              links: links,
              sent: sent,
            ),
          ),
        ),
      );
      await tester.pump();
      sent.add(key, 'came');
      await tester.pump();
      // The hook came, and the conversation's place has not moved yet.
      said = [...said, prompt('came', seconds: 1)];
      now = start.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      await tester.pump();
      expect(sent.of(key), isEmpty);
      expect(asides(tester), isNot(contains('не дошло')));
      expect('came'.allMatches(text(tester)), hasLength(1));
    });

    // The second review of 2026-12-05: a read slow or failed, a page
    // rebuilt meanwhile, said it lost on a read of before.
    testWidgets('says a prompt sent did not get there only by a read that '
        'answered since it was due', (tester) async {
      final sent = SentPrompts(clock: () => now);
      var asked = 0;
      Completer<List<ConversationEntry>?>? waiting;
      Future<List<ConversationEntry>?> read(String _) {
        asked++;
        if (asked == 1) return Future.value([prompt('hello')]);
        return (waiting = Completer()).future;
      }

      Future<void> page() => tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: ConversationView(
              session: row(),
              read: read,
              links: links,
              sent: sent,
            ),
          ),
        ),
      );
      await page();
      await tester.pump();
      sent.add(key, 'lost one');
      await tester.pump();

      now = start.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      expect(asked, 2);
      // Rebuilt while it reads: no word yet, and no second read.
      await page();
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(asides(tester), isNot(contains('не дошло')));
      expect(asked, 2);

      // It failed: still no word, and it reads again a little later.
      waiting!.complete(null);
      await tester.pump();
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(asides(tester), isNot(contains('не дошло')));
      expect(asked, 2);
      now = now.add(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      expect(asked, 3);
      waiting!.complete([prompt('hello')]);
      await tester.pump();
      await tester.pump();
      expect(asides(tester), contains('не дошло'));
    });

    // The second review of 2026-12-05.
    testWidgets('a prompt sent waits while a question of the agent is open, '
        'and when the page first sees the agent at work', (tester) async {
      final sent = SentPrompts(clock: () => now);
      sent.add(key, 'earlier');
      // Said before it was sent: it brings nothing.
      final said = [prompt('hello', seconds: -100)];
      now = start.add(const Duration(seconds: 45));
      await show(tester, sent, row(state: 'working'), said);
      await tester.pump();
      await tester.pump();
      expect(text(tester), contains('earlier'));
      expect(asides(tester), isNot(contains('не дошло')));

      await show(
        tester,
        sent,
        row(state: 'waitingInput', askingSince: '2026-12-05T10:00:40.000Z'),
        said,
      );
      now = now.add(SentPrompts.patience * 2);
      await tester.pump(SentPrompts.patience * 2);
      await tester.pump();
      expect(asides(tester), isNot(contains('не дошло')));

      // The question answered and the agent quiet, it is said lost.
      await show(tester, sent, row(state: 'waitingInput'), said);
      now = now.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      await tester.pump();
      expect(asides(tester), contains('не дошло'));
    });

    // The second review of 2026-12-05, its mutation M4.
    testWidgets('the page listens to the book it is given now', (tester) async {
      final first = SentPrompts(clock: () => now);
      final second = SentPrompts(clock: () => now);
      final said = [prompt('hello', seconds: -100)];
      await show(tester, first, row(), said);
      await tester.pump();
      await show(tester, second, row(), said);
      await tester.pump();
      second.add(key, 'to the second');
      await tester.pump();
      expect(text(tester), contains('to the second'));
    });

    // The second review of 2026-12-05: History opened only once codex's
    // row had its conversation.
    testWidgets("codex's prompts sent before its conversation are on its "
        'page opened after', (tester) async {
      final sent = SentPrompts(clock: () => now);
      final bare = AgentSession.fromJson(
        agentSessionJson(state: 'idleInferred'),
      );
      sent.add(sentKeyOfRow(bare), 'first');
      final named = AgentSession.fromJson({
        ...agentSessionJson(state: 'idleInferred'),
        'conversation': {'key': 'codex:a', 'length': 1},
      });
      await show(tester, sent, named, const []);
      await tester.pump();
      expect(sent.of(sentKeyOfRow(bare)), isEmpty);
      expect(text(tester), contains('first'));

      // The third review of 2026-12-05: its thread known, no conversation
      // yet.
      sent.add(sentKeyOfRow(bare), 'second');
      await tester.pumpWidget(const SizedBox());
      final threaded = AgentSession.fromJson({
        ...agentSessionJson(state: 'idleInferred'),
        'thread_id': 't',
      });
      await show(tester, sent, threaded, const []);
      await tester.pump();
      expect(sent.of(sentKeyOfRow(bare)), isEmpty);
      expect(text(tester), contains('second'));
    });

    // The review of 2026-12-05: a codex process keeps its row from thread
    // to thread.
    testWidgets("codex's prompts wait under its conversation, and under its "
        'row until it has one', (tester) async {
      final sent = SentPrompts(clock: () => now);
      AgentSession codex({String? conversation}) => AgentSession.fromJson({
        ...agentSessionJson(state: 'idleInferred'),
        'conversation': ?switch (conversation) {
          final key? => {'key': key, 'length': 1},
          null => null,
        },
      });
      final bare = codex();
      expect(sentKeyOf(bare), sentKeyOfRow(bare));
      expect(sentKeyOf(codex(conversation: 'codex:a')), 'conversation codex:a');

      await show(tester, sent, bare, const []);
      sent.add(sentKeyOf(bare), 'first');
      await show(tester, sent, codex(conversation: 'codex:a'), const []);
      await tester.pump();
      expect(sent.of(sentKeyOfRow(bare)), isEmpty);
      expect(sent.of('conversation codex:a').map((each) => each.text), [
        'first',
      ]);

      // Another thread of the same process has nothing of it.
      await show(tester, sent, codex(conversation: 'codex:b'), const []);
      await tester.pump();
      // An empty page: nothing sent waits on it.
      expect(find.byType(MdGridView), findsNothing);
      expect(sent.of('conversation codex:a'), hasLength(1));
    });

    Future<void> view(
      WidgetTester tester,
      SentPrompts sent,
      AgentSession of,
      Future<List<ConversationEntry>?> Function(String key) read, {
      HistoryFilter filter = HistoryFilter.all,
    }) => tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: ConversationView(
            session: of,
            read: read,
            links: links,
            sent: sent,
            filter: filter,
          ),
        ),
      ),
    );

    AgentSession codex({String? thread, String? conversation}) =>
        AgentSession.fromJson({
          ...agentSessionJson(state: 'idleInferred'),
          'thread_id': ?thread,
          'conversation': ?switch (conversation) {
            final key? => {'key': key, 'length': 1},
            null => null,
          },
        });

    // The third review of 2026-12-05: one process of codex goes from
    // thread to thread under one page.
    testWidgets("a read of one thread says nothing lost of another's", (
      tester,
    ) async {
      final sent = SentPrompts(clock: () => now);
      final b = codex(thread: 'b', conversation: 'codex:b');
      sent.add(sentKeyOf(b), 'to b');
      sent.add(sentKeyOf(b), '/clear');
      now = start.add(SentPrompts.patience + const Duration(seconds: 1));
      final reading = Completer<List<ConversationEntry>?>();
      Future<List<ConversationEntry>?> read(String key) =>
          key == 'codex:b' ? reading.future : Future.value(const []);
      await view(
        tester,
        sent,
        codex(thread: 'a', conversation: 'codex:a'),
        read,
      );
      await tester.pump();
      await view(tester, sent, b, read);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(asides(tester), isNot(contains('не дошло')));
      expect(sent.held(sent.of(sentKeyOf(b)).first), isFalse);
      expect(sent.of(sentKeyOf(b)), hasLength(2));

      reading.complete(const []);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(asides(tester), contains('не дошло'));
      expect(sent.of(sentKeyOf(b)).map((each) => each.text), ['to b']);
    });

    // The third review of 2026-12-05: nothing to read, the page wakes all
    // the same once a prompt is due.
    testWidgets('a row with no conversation says a prompt lost when it is '
        'due, a command gone', (tester) async {
      final sent = SentPrompts(clock: () => now);
      final bare = codex();
      await view(tester, sent, bare, (_) async => const []);
      sent.add(sentKeyOf(bare), 'hello');
      await tester.pump();
      expect(asides(tester), isNot(contains('не дошло')));
      now = start.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      await tester.pump();
      expect(asides(tester), contains('не дошло'));

      sent.add(sentKeyOf(bare), '/clear');
      await tester.pump();
      now = now.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      await tester.pump();
      expect(sent.of(sentKeyOf(bare)).map((each) => each.text), ['hello']);
    });

    // The third review of 2026-12-05: what a page of tasks does not show,
    // it does not hold.
    testWidgets('a page of tasks holds no prompt lost', (tester) async {
      final sent = SentPrompts(clock: () => now);
      Future<List<ConversationEntry>?> read(String _) async => [
        prompt('hello'),
      ];
      await view(tester, sent, row(), read, filter: HistoryFilter.tasks);
      await tester.pump();
      final lost = sent.add(key, 'lost one')!;
      await tester.pump();
      now = start.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      await tester.pump();
      expect(sent.held(lost), isFalse);

      // At work, the page of prompts has it waiting.
      await view(
        tester,
        sent,
        row(state: 'working'),
        read,
        filter: HistoryFilter.prompts,
      );
      await tester.pump();
      expect(asides(tester), isNot(contains('не дошло')));

      // Shown lost on the page of prompts, it stays so at work.
      await view(tester, sent, row(), read, filter: HistoryFilter.prompts);
      now = now.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      await tester.pump();
      expect(asides(tester), contains('не дошло'));
      await view(
        tester,
        sent,
        row(state: 'working'),
        read,
        filter: HistoryFilter.prompts,
      );
      await tester.pump();
      expect(asides(tester), contains('не дошло'));
    });

    // The third review of 2026-12-05: an answer overtaken by a later one
    // is not taken.
    testWidgets('takes no read overtaken by a later one', (tester) async {
      final sent = SentPrompts(clock: () => now);
      final slow = Completer<List<ConversationEntry>?>();
      var asked = 0;
      Future<List<ConversationEntry>?> read(String _) => switch (++asked) {
        1 => Future.value([prompt('hello')]),
        2 => slow.future,
        _ => Future.value([prompt('hello'), prompt('came', seconds: 1)]),
      };
      await view(tester, sent, row(), read);
      await tester.pump();
      sent.add(key, 'came');
      await view(tester, sent, row(length: 2), read);
      await tester.pump();
      await view(tester, sent, row(length: 3), read);
      await tester.pump();
      expect(asked, 3);
      expect(sent.of(key), isEmpty);
      slow.complete([prompt('hello')]);
      await tester.pump();
      await tester.pump();
      expect('came'.allMatches(text(tester)), hasLength(1));
    });

    // Codex review of task 190: the newer read answered first, its page
    // found the older still out and set no wake; the older, answering
    // last, sets it.
    testWidgets('an overtaken read answering last wakes the page for what '
        'is due', (tester) async {
      final sent = SentPrompts(clock: () => now);
      final older = Completer<List<ConversationEntry>?>();
      var asked = 0;
      Future<List<ConversationEntry>?> read(String _) =>
          ++asked == 1 ? older.future : Future.value([prompt('hello')]);

      await view(tester, sent, row(state: 'working'), read);
      sent.add(key, '/rename epic');
      await tester.pump();
      await view(tester, sent, row(state: 'working', length: 2), read);
      await tester.pump();
      expect(asked, 2);

      older.complete([prompt('hello')]);
      await tester.pump();
      now = start.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      await tester.pump(Duration.zero);
      await tester.pump();
      expect(asked, 3);
      expect(sent.of(key), isEmpty);
      expect(text(tester), isNot(contains('/rename epic')));
    });

    // Codex review of task 190, the second round: the older read is of the
    // thread the page left, with nothing waiting under it.
    testWidgets("an overtaken read of a thread left wakes the page for the "
        "thread it shows", (tester) async {
      final sent = SentPrompts(clock: () => now);
      final a = codex(thread: 'thread-a', conversation: 'codex:thread-a');
      final b = codex(thread: 'thread-b', conversation: 'codex:thread-b');
      final older = Completer<List<ConversationEntry>?>();
      final newer = Completer<List<ConversationEntry>?>();
      final asked = <String>[];
      Future<List<ConversationEntry>?> read(String key) {
        asked.add(key);
        return switch (asked.length) {
          1 => older.future,
          2 => newer.future,
          _ => Future.value(const []),
        };
      }

      await view(tester, sent, a, read);
      await view(tester, sent, b, read);
      sent.add(sentKeyOf(b), '/status');
      newer.complete(const []);
      await tester.pump();
      expect(sent.of(sentKeyOf(a)), isEmpty);
      expect(text(tester), contains('/status'));

      older.complete(const []);
      await tester.pump();
      now = start.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      await tester.pump(Duration.zero);
      await tester.pump();
      expect(asked, ['codex:thread-a', 'codex:thread-b', 'codex:thread-b']);
      expect(sent.of(sentKeyOf(b)), isEmpty);
    });

    // Codex review of task 190: a read that fails at the command's time
    // lets it go all the same.
    testWidgets('a read failing once a command is due lets it go', (
      tester,
    ) async {
      final sent = SentPrompts(clock: () => now);
      var asked = 0;
      Future<List<ConversationEntry>?> read(String _) async =>
          ++asked == 2 ? null : [prompt('hello')];

      await view(tester, sent, row(state: 'working'), read);
      await tester.pump();
      sent.add(key, '/rename epic');
      sent.add(key, 'later');
      await tester.pump();
      now = start.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience);
      await tester.pump();
      expect(asked, 2);
      expect(sent.of(key).map((each) => each.text), ['later']);
      expect(text(tester), isNot(contains('/rename epic')));
    });

    // The third review of 2026-12-05: a read begun before a command was
    // due does not let it go.
    testWidgets('lets a command go by a read begun once it was due', (
      tester,
    ) async {
      final sent = SentPrompts(clock: () => now);
      var asked = 0;
      Completer<List<ConversationEntry>?>? waiting;
      Future<List<ConversationEntry>?> read(String _) {
        asked++;
        if (asked == 1) return Future.value([prompt('hello')]);
        return (waiting = Completer()).future;
      }

      await view(tester, sent, row(), read);
      await tester.pump();
      sent.add(key, '/one');
      now = start.add(const Duration(seconds: 2));
      sent.add(key, '/two');
      await tester.pump();

      now = start.add(SentPrompts.patience);
      await tester.pump(SentPrompts.patience - const Duration(seconds: 2));
      expect(asked, 2);
      now = start.add(SentPrompts.patience + const Duration(seconds: 3));
      waiting!.complete([prompt('hello')]);
      await tester.pump();
      expect(sent.of(key).map((each) => each.text), ['/two']);

      // Its own read lets it go.
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(asked, 3);
      waiting!.complete([prompt('hello')]);
      await tester.pump();
      expect(sent.of(key), isEmpty);
    });
  });
}

final class _Opener implements LinkOpener {
  const _Opener();

  @override
  Future<bool> open(Uri uri) async => true;

  @override
  Future<bool> select(String path) async => true;
}

/// A picture of a pixel.
const _png = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00, //
  0x0d, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82, //
];
