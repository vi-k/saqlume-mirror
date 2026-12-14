import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/compaction_waits.dart';
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/sent_prompts.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/conversation.dart';

import '../support/snapshot_fixtures.dart';

/// The owner's compaction, as the window lives through it (task 318): a
/// prompt of the Conversation waits for its end, and one typed in it
/// before the window heard of it, which the agent dropped, goes again once.
void main() {
  final start = DateTime.utc(2026, 12, 14, 6, 9);
  late List<String> typed;
  late FakeAsync time;
  late HeldSends held;
  late SentPrompts sent;
  late CompactionWaits waits;
  late List<ConversationEntry>? conversation;
  late int reads;

  DateTime now() => start.add(time.elapsed);
  String at(Duration offset) => start.add(offset).toIso8601String();

  AgentSession row({String? compactingSince, (String, String)? last}) =>
      AgentSession.fromJson({
        ...agentSessionJson(jobId: 'job-1'),
        'conversation': {'key': 'conversation-1', 'length': 3},
        'compacting_since': ?compactingSince,
        if (last case (final started, final ended))
          'last_compaction': {'started_at': started, 'ended_at': ended},
      });

  /// A prompt of the field, as `ConversationPrompt` holds it: given, it is
  /// typed and told the book of prompts sent, as a console does.
  void send(String text) => held.hold(
    'session-1',
    HeldSend(
      kind: HeldKind.prompt,
      text: text,
      go: () {
        typed.add(text);
        sent.add(sentKeyOfJob('job-1'), text);
      },
      back: () => typed.add('back $text'),
    ),
  );

  ConversationEntry prompt(String text, Duration offset) => ConversationEntry(
    kind: ConversationEntryKind.prompt,
    text: text,
    at: start.add(offset),
  );

  void run(void Function() body) => fakeAsync((fake) {
    time = fake;
    typed = [];
    conversation = [];
    reads = 0;
    held = HeldSends(clock: now);
    sent = SentPrompts(clock: now);
    waits = CompactionWaits(
      held: held,
      sent: sent,
      clock: now,
      read: (key) async {
        expect(key, 'conversation-1');
        reads++;
        return conversation;
      },
    );
    body();
  });

  test('a prompt sent while it goes on is typed once it ends', () {
    run(() {
      waits.saw([row(compactingSince: at(Duration.zero))]);
      send('dalshe');
      time.elapse(const Duration(seconds: 30));
      expect(typed, isEmpty);
      expect(held.waits('session-1'), isTrue);
      waits.saw([
        row(last: (at(Duration.zero), at(const Duration(seconds: 29)))),
      ]);
      expect(typed, ['dalshe']);
      time.elapse(CompactionWaits.grace + const Duration(seconds: 1));
      expect(typed, ['dalshe'], reason: 'typed after its end, not again');
    });
  });

  test('a prompt typed before the window heard of it goes again', () {
    run(() {
      send('dalshe');
      time.elapse(heldSendDelay);
      expect(typed, ['dalshe']);
      // The compaction began a second before, and the snapshot that says
      // it ended is the first to say it at all.
      time.elapse(const Duration(seconds: 1));
      waits.saw([
        row(
          last: (
            at(const Duration(seconds: 2)),
            at(const Duration(seconds: 4)),
          ),
        ),
      ]);
      expect(typed, ['dalshe'], reason: 'not before the grace');
      time.elapse(CompactionWaits.grace);
      expect(reads, 1);
      expect(typed, ['dalshe', 'dalshe']);
      expect(sent.of(sentKeyOfJob('job-1')).map((each) => each.text), [
        'dalshe',
      ], reason: 'the first is out of the book: no «не дошло» on it');
      waits.saw([
        row(
          last: (
            at(const Duration(seconds: 2)),
            at(const Duration(seconds: 4)),
          ),
        ),
      ]);
      time.elapse(const Duration(minutes: 1));
      expect(typed, hasLength(2), reason: 'once');
    });
  });

  // The owner's word of 2026-12-14 on the trial: «я отправил /compact и
  // сразу за ним hi. но что-то как будто пошло не так». Claude Code said
  // «Not enough messages to compact», the hook said its start all the same,
  // «hi» ended it, and the window typed `/compact` again, which then
  // compacted the conversation after the turn.
  test('a command is never typed again', () {
    run(() {
      send('/compact');
      time.elapse(const Duration(milliseconds: 500));
      send('hi');
      time.elapse(heldSendDelay);
      expect(typed, ['/compact', 'hi']);
      conversation = [prompt('hi', heldSendDelay)];
      waits.saw([
        row(
          last: (
            at(heldSendDelay - const Duration(milliseconds: 470)),
            at(heldSendDelay + const Duration(milliseconds: 60)),
          ),
        ),
      ]);
      time.elapse(CompactionWaits.grace + const Duration(seconds: 1));
      expect(typed, ['/compact', 'hi']);
    });
  });

  test('a prompt the agent took is not typed again', () {
    run(() {
      send('dalshe');
      time.elapse(heldSendDelay);
      conversation = [prompt('dalshe', const Duration(seconds: 9))];
      time.elapse(const Duration(seconds: 6));
      waits.saw([
        row(
          last: (
            at(const Duration(seconds: 2)),
            at(const Duration(seconds: 8)),
          ),
        ),
      ]);
      time.elapse(CompactionWaits.grace);
      expect(reads, 1);
      expect(typed, ['dalshe']);
      expect(sent.of(sentKeyOfJob('job-1')), isEmpty, reason: 'brought');
    });
  });

  test('nothing goes again where the conversation is not read', () {
    run(() {
      conversation = null;
      send('dalshe');
      time.elapse(heldSendDelay);
      waits.saw([
        row(
          last: (
            at(const Duration(seconds: 2)),
            at(const Duration(seconds: 4)),
          ),
        ),
      ]);
      time.elapse(CompactionWaits.grace);
      expect(typed, ['dalshe']);
    });
  });

  test('a prompt given well before the compaction is not taken', () {
    run(() {
      send('before');
      time.elapse(heldSendDelay);
      time.elapse(const Duration(seconds: 20));
      waits.saw([
        row(
          last: (
            at(const Duration(seconds: 23)),
            at(const Duration(seconds: 40)),
          ),
        ),
      ]);
      time.elapse(const Duration(minutes: 1));
      expect(reads, 0);
      expect(typed, ['before']);
    });
  });

  test('the agent own compaction holds nothing', () {
    run(() {
      // No `compacting_since`: the helper says the owner's alone.
      waits.saw([row()]);
      send('dalshe');
      time.elapse(heldSendDelay);
      expect(typed, ['dalshe']);
    });
  });
}
