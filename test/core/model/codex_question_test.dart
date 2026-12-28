import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/codex_question.dart';

void main() {
  CodexQuestion asked(List<(String, String)> questions) =>
      CodexQuestion.listFromJson([
        {
          'id': 'item-1:0',
          'session_id': 'thread',
          'since': '2026-12-27T17:04:00Z',
          'questions': [
            for (final (question, _) in questions)
              {
                'question': question,
                'options': [
                  {'label': 'Yes'},
                ],
              },
          ],
          'names': [for (final (_, name) in questions) name],
        },
      ]).single;

  Object? read(String reply) {
    final lines = reply.split('\n');
    expect(lines.first, '<send_user_message_question_reply>');
    expect(lines.last, '</send_user_message_question_reply>');
    expect(lines, hasLength(3));
    return jsonDecode(lines[1]);
  }

  // Codex's own cases, `answered_question_tests.rs` of 0.180.0.
  test('the reply is as codex writes it: the question short, on one line, '
      'its signs spelled out', () {
    final question = r'$skill @plugin ' + 'é\n' * 1000;
    const name = r'["request_user_input_async","$message",1]';
    const answer = 'A "quoted" answer\nwith a second line';
    final reply = asked([(question, name)]).replyTo([answer]);
    expect(reply, isNot(contains(RegExp(r'[$@]'))));
    var kept = question;
    while (utf8.encode(kept).length > 512) {
      kept = kept.substring(0, kept.length - 1);
    }
    expect(read(reply), [
      {
        'answer': answer,
        'question': kept.replaceAll('\n', ' '),
        'questionItemId': name,
      },
    ]);
  });

  test('a name too long sends all as quotes with the answers under them', () {
    expect(
      asked([(r'Use $foo or @bar?', 'x' * 513)]).replyTo([r'Use $baz']),
      '> Re: Use \$foo or @bar?\n\nUse \$baz',
    );
    // Codex takes no reply with anything beside it.
    expect(
      asked([('One?', 'a'), ('Two?', 'x' * 513)]).replyTo(['1', '2']),
      '> One?\n\n1\n\n> Two?\n\n2',
    );
  });

  test('a question left unanswered is not in the reply', () {
    final question = asked([('One?', 'a'), ('Two?', 'b'), ('Three?', 'c')]);
    expect(read(question.replyTo(['1', null, '3'])), [
      {'answer': '1', 'question': 'One?', 'questionItemId': 'a'},
      {'answer': '3', 'question': 'Three?', 'questionItemId': 'c'},
    ]);
    expect(question.wordsOf(['1', null, '3']), '> One?\n\n1\n\n> Three?\n\n3');
  });

  test('one with no names of its questions is none', () {
    expect(CodexQuestion.listFromJson(null), isEmpty);
    expect(
      CodexQuestion.listFromJson([
        {
          'id': 'q',
          'session_id': 's',
          'since': '2026-12-27T17:04:00Z',
          'questions': [
            {'question': 'One?', 'options': <Object?>[]},
          ],
          'names': <Object?>[],
        },
      ]),
      isEmpty,
    );
  });
}
