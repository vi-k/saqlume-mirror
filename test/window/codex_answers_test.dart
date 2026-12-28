import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/console_conductor.dart';
import 'package:saqlume/console/conversation_prompt.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/window/codex_answers.dart';

import '../support/fake_console_pty.dart';
import '../support/snapshot_fixtures.dart';

void main() {
  AgentSession row({bool asks = true, String thread = 't'}) =>
      AgentSession.fromJson({
        ...agentSessionJson(id: 'cx', vendor: 'codex', state: 'working'),
        'conversation_id': thread,
        'conversation': {'key': 'codex:$thread', 'length': 1},
        if (asks)
          'codex_questions': [
            {
              'id': 'item:0',
              'session_id': 't',
              'since': '2026-12-27T17:04:00Z',
              'questions': [
                {'question': 'Перенести?', 'options': <Object?>[]},
              ],
              'names': ['n'],
            },
          ],
      });
  final question = row().codexQuestions.single;
  const reply =
      '<send_user_message_question_reply>\n'
      '[{"answer":"Да","question":"Перенести?","questionItemId":"n"}]\n'
      '</send_user_message_question_reply>';

  setUp(conversationPromptDrafts.clear);
  tearDown(conversationPromptDrafts.clear);

  /// What came of the answer «Да» with [screen] shown by codex, and what
  /// was typed.
  /// [after]: the row by the time the Return is due, codex's composer with
  /// the answer in it.
  (bool?, List<String>) answered(
    String screen, {
    AgentSession? now,
    AgentSession? after,
  }) {
    late (bool?, List<String>) result;
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      addTearDown(world.cleanUp);
      final conductor = ConsoleConductor(
        runtime: world.runtime(clock: () => DateTime.utc(2026, 12, 27)),
        limit: 10,
      );
      final terminal = conductor.openTerminal('/Users/owner');
      unawaited(
        terminal.shell.start(folder: '/Users/owner', columns: 80, rows: 24),
      );
      async.flushMicrotasks();
      final shell = world.ptys.last..say(screen);
      async.flushMicrotasks();
      shell.written.clear();
      bool? taken;
      var shown = now ?? row();
      unawaited(
        answerCodexQuestion(terminal, () => shown, question, [
          'Да',
        ], draft: promptDraftKey(row())).then((value) => taken = value),
      );
      if (after != null) {
        shell.say('\x1b[2J\x1b[H› <send_user_message_question_reply>');
        shown = after;
      }
      async.elapse(const Duration(seconds: 1));
      result = (taken, [...shell.written]);
      unawaited(conductor.releaseAll());
      async.elapse(const Duration(seconds: 3));
    });
    return result;
  }

  test("an answer goes into codex's composer as its reply, and is sent", () {
    final (taken, typed) = answered('\x1b[?2004h\r\n› ');
    expect(taken, isTrue);
    expect(typed, ['\x1b[200~$reply\x1b[201~', '\r']);
  });

  test('nothing is typed over a question raised in the console, nor over '
      "the owner's line", () {
    for (final screen in [
      '› Перенеси\r\n\r\n  Как?\r\n\r\n  Type your answer\r\n\r\n'
          '  enter submit   ⌃] skip',
      '\r\n› 1. Yes, proceed\r\n  2. No',
      '\r\n› моя строка',
    ]) {
      final (taken, typed) = answered('\x1b[?2004h$screen');
      expect(taken, isNull, reason: screen);
      expect(typed, isEmpty, reason: screen);
    }
  });

  test('once codex asks no more, the answer waits in the field of the '
      'conversation it was asked in, another shown by then', () {
    for (final thread in ['t', 'after-new']) {
      conversationPromptDrafts.clear();
      final now = row(asks: false, thread: thread);
      final (taken, typed) = answered('\x1b[?2004h\r\n› ', now: now);
      expect(taken, isFalse);
      expect(typed, isEmpty);
      expect(
        conversationPromptDrafts.find(promptDraftKey(row()))?.text,
        '> Перенести?\n\nДа',
      );
      if (thread != 't') {
        expect(conversationPromptDrafts.find(promptDraftKey(now)), isNull);
      }
    }
  });

  // The review of task 518, finding 2.
  test('a turn over before the Return: the answer is wiped off the composer '
      'and waits in the field', () {
    final (taken, typed) = answered(
      '\x1b]133;A\x07% \x1b]133;B\x07codex\r\n\x1b]133;C\x07'
      '\x1b[?2004h\r\n› ',
      after: row(asks: false),
    );
    expect(taken, isFalse);
    expect(typed, ['\x1b[200~$reply\x1b[201~', '\x03']);
    expect(
      conversationPromptDrafts.find(promptDraftKey(row()))?.text,
      '> Перенести?\n\nДа',
    );
  });

  // The review of task 518, finding 5.
  test(
    'answers taken back go into the field only where codex asks no more',
    () {
      bool back(AgentSession? now) =>
          codexAnswersBack(now, question, ['Да'], draft: promptDraftKey(row()));
      expect(back(row()), isFalse);
      expect(back(null), isFalse);
      expect(conversationPromptDrafts.find(promptDraftKey(row())), isNull);
      expect(back(row(asks: false)), isTrue);
      expect(
        conversationPromptDrafts.find(promptDraftKey(row()))?.text,
        '> Перенести?\n\nДа',
      );
    },
  );
}
