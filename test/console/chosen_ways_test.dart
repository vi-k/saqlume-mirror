import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/action_log.dart';
import 'package:saqlume/console/chosen_ways.dart';
import 'package:saqlume/core/model/agent_session.dart';

import '../support/action_log_heard.dart';
import '../support/snapshot_fixtures.dart';

void main() {
  final first = DateTime.utc(2026, 11, 29, 11);
  final later = DateTime.utc(2026, 11, 29, 12);

  test('a way chosen stays chosen in its own list', () {
    final ways = ChosenWays();
    ways.choose('s', 'да, собери', list: first);
    ways.choose('s', 'почини тесты', list: first);
    expect(ways.of('s', list: first), {'да, собери', 'почини тесты'});
    expect(ways.of('other', list: first), isEmpty);
  });

  // «не надо в новом списке отмечать серым то, что нажималось ранее, а не
  // сейчас. если вернула мне ту же подсказку, значит так надо» (the owner,
  // 2026-11-29).
  test('a later list starts with none chosen, the same way in it too', () {
    final ways = ChosenWays();
    ways.choose('s', 'да, собери', list: first);
    expect(ways.of('s', list: later), isEmpty);

    ways.choose('s', 'почини тесты', list: later);
    expect(ways.of('s', list: later), {'почини тесты'});
  });

  // The review of task 208, finding 1: the window's ways under an error
  // are a list of their own, and the session's lists and theirs are chosen
  // of by turns.
  test("a way chosen of one list leaves another's chosen, the last few "
      'kept', () {
    final ways = ChosenWays();
    final underError = (windowWaysAfter: later);
    ways.choose('s', 'да, собери', list: first);
    ways.choose('s', 'продолжи', list: underError);
    expect(ways.of('s', list: first), {'да, собери'});
    expect(ways.of('s', list: underError), {'продолжи'});
    ways.choose('s', 'почини тесты', list: first);
    expect(ways.of('s', list: underError), {'продолжи'});

    for (var minute = 1; minute <= 3; minute++) {
      ways.choose('s', 'да', list: later.add(Duration(minutes: minute)));
    }
    expect(ways.of('s', list: underError), isEmpty, reason: 'the oldest');
    expect(ways.of('s', list: first), {'да, собери', 'почини тесты'});
  });

  // The review of task 208, round 2, finding 2.
  test('ways chosen of spent lists are kept apart and push out none of '
      'those of the lists shown', () {
    final ways = ChosenWays();
    final underError = (windowWaysAfter: later);
    ways.choose('s', 'продолжи', list: underError);
    for (var minute = 1; minute <= 5; minute++) {
      final spent = spentWaysList(first.subtract(Duration(minutes: minute)));
      ways.choose('s', 'да', list: spent);
      expect(ways.of('s', list: spent), {'да'});
    }
    expect(ways.of('s', list: underError), {'продолжи'});
    expect(
      ways.of(
        's',
        list: spentWaysList(first.subtract(const Duration(minutes: 1))),
      ),
      isEmpty,
      reason: 'the oldest spent one',
    );
    expect(
      ways.of('s', list: first.subtract(const Duration(minutes: 5))),
      isEmpty,
      reason: 'apart from a shown list of the same time',
    );
  });

  // «подсказки вносят текст в это поле» (the owner's task 74, 2026-12-03):
  // History's prompt takes the ways pressed on its page, and with none
  // offered they are not pressed.
  test("History's prompt takes the ways while it offers, none after", () {
    final ways = ChosenWays();
    final first = <String>[];
    final second = <String>[];
    void toFirst(String text, {required bool send, Object? list}) =>
        first.add(text);
    void toSecond(String text, {required bool send, Object? list}) =>
        second.add(text);

    expect(ways.takes('s'), isFalse);
    expect(ways.press('s', 'a', send: true), isFalse);
    ways.offer('s', toFirst);
    expect(ways.press('s', 'b', send: true), isTrue);
    ways.offer('s', toSecond);
    ways.withdraw('s', toFirst);
    expect(ways.press('s', 'c', send: true), isTrue, reason: 'offered since');
    expect(first, ['b']);
    expect(second, ['c']);

    ways.withdraw('s', toSecond);
    expect(ways.takes('s'), isFalse);
    expect(ways.press('s', 'd', send: true), isFalse);
  });

  test("a prompt written in History goes to the session's console", () {
    final ways = ChosenWays();
    final sent = <String>[];
    final dropped = <String>[];
    bool take(
      String text, {
      required List<String> images,
      required void Function() onDropped,
      void Function()? onTakenBack,
      int? turn,
    }) {
      sent.add(text);
      onDropped();
      return true;
    }

    TakePrompt bind() => take;
    final bound = bind;
    void drop(String text) => dropped.add(text);
    expect(
      ways.sendPrompt('s', 'a', onDropped: () => drop('a')),
      isFalse,
      reason: 'none takes it',
    );
    ways.offerPrompt('s', bound);
    expect(ways.takesPrompt('s'), isTrue);
    expect(
      ways.sendPrompt('s', 'почини\nтесты', onDropped: () => drop('почини')),
      isTrue,
    );
    expect(ways.sendPrompt('other', 'b', onDropped: () => drop('b')), isFalse);
    ways.withdrawPrompt('s', bound);
    expect(ways.sendPrompt('s', 'c', onDropped: () => drop('c')), isFalse);
    expect(sent, ['почини\nтесты']);
    expect(dropped, ['почини'], reason: "the console's to call");
  });

  // «заведи лог на нажатия на подсказки» (the owner, task 355).
  group('a way pressed goes into the journal', () {
    late List<Map<String, Object?>> said;

    setUp(() => said = actionsHeard());

    AgentSession row(Map<String, Object?> more) =>
        AgentSession.fromJson({...agentSessionJson(id: 'row-1'), ...more});

    test('with its session, words, how and where', () async {
      final session = row({
        'vendor': 'claude',
        'name': 'saqlume#355',
        'conversation_id': '7bf3895b-e015-4724-af20-a6c2b541054f',
      });
      wayPressed(session, 'влей', send: true, place: WayPlace.strip);
      wayPressed(
        session,
        'собери\nи покажи\n',
        send: false,
        place: WayPlace.conversation,
      );
      await actionLog.flush();
      expect(
        [for (final each in said) each..remove('timestamp')],
        [
          {
            'event': 'suggestion_pressed',
            'place': 'strip',
            'how': 'sent',
            'offered_by': 'session',
            'agent': 'claude',
            'session_id': '7bf3895b-e015-4724-af20-a6c2b541054f',
            'row_id': 'row-1',
            'session_name': 'saqlume#355',
            'text': 'влей',
          },
          {
            'event': 'suggestion_pressed',
            'place': 'conversation',
            'how': 'inserted',
            'offered_by': 'session',
            'agent': 'claude',
            'session_id': '7bf3895b-e015-4724-af20-a6c2b541054f',
            'row_id': 'row-1',
            'session_name': 'saqlume#355',
            'text': 'собери\nи покажи',
          },
        ],
      );
    });

    test("the window's own under an error are told apart, spent too, and a "
        'session with no name or id says neither', () async {
      final session = row({'name': null});
      final underError = (windowWaysAfter: later);
      for (final list in [underError, spentWaysList(underError), later]) {
        wayPressed(
          session,
          'continue',
          send: true,
          place: WayPlace.strip,
          list: list,
        );
      }
      await actionLog.flush();
      expect(
        [for (final each in said) each['offered_by']],
        ['error', 'error', 'session'],
      );
      expect(said.first.keys, isNot(contains('session_name')));
      expect(said.first.keys, isNot(contains('session_id')));
    });

    // The review of task 355: a job with no process keeps its conversation's
    // id apart from a process's.
    test("a sleeping job's with its conversation's id", () async {
      final session = UnloadedSession.fromJson(
        unloadedSessionJson(
          conversationId: '7bf3895b-e015-4724-af20-a6c2b541054f',
        ),
      ).asRow;
      expect(session.conversationId, isNull, reason: 'it names a process');
      wayPressed(session, 'влей', send: true, place: WayPlace.conversation);
      await actionLog.flush();
      expect(said.single['session_id'], '7bf3895b-e015-4724-af20-a6c2b541054f');
    });

    // The name the window shows, as the owner will look for it.
    test("with the owner's name for the session, lost by its agent", () async {
      final session = row({'name': '975e0f1b', 'forgotten_name': 'release'});
      wayPressed(session, 'влей', send: true, place: WayPlace.strip);
      await actionLog.flush();
      expect(said.single['session_name'], 'release');
    });

    test('a journal that cannot be written leaves the way chosen', () async {
      actionLog.writeTo((_) => throw StateError('no disk'));
      final session = row(const {});
      wayPressed(
        session,
        'влей',
        send: true,
        place: WayPlace.strip,
        list: first,
      );
      await actionLog.flush();
      expect(chosenWays.of(session.id, list: first), {'влей'});
    });
  });
}
