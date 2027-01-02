import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_card.dart';
import 'package:saqlume/tracker/tracker_filter.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_page.dart' show trackerNoted;
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_row_entries.dart';
import 'package:saqlume/tracker/tracker_wait_dialog.dart';

// A task waiting on others (task 135), as the window reads, sorts and says it.

TrackerItem _item(
  int number, {
  String status = 'open',
  Map<String, Object?> more = const {},
}) => TrackerItem.fromJson({
  'number': number,
  'folder': '$number',
  'is_epic': false,
  'epic': null,
  'title': 'Task $number',
  'status': status,
  'order': 1024 * (100 - number),
  'closed': null,
  'entries': 0,
  'images': 0,
  'header_broken': false,
  'duplicate': false,
  ...more,
});

TrackerList _list(List<TrackerItem> items) => TrackerList(
  project: '/dev/a',
  exists: true,
  revision: 1,
  items: items,
  aliases: const {},
  notes: null,
);

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final ru = lookupAppLocalizations(const Locale('ru'));

  test('a waiting task reads its waits; a woken one its woke', () {
    final waiting = _item(
      11,
      status: 'waiting',
      more: {
        'waits': [10, 12],
      },
    );
    expect(waiting.status, TrackerStatus.waiting);
    expect(waiting.waits, [10, 12]);
    expect(waiting.woke, isNull);
    final woken = _item(11, more: {'woke': '2026-12-06T10:00:00+05:00'});
    expect(woken.waits, isEmpty);
    expect(woken.woke, '2026-12-06T10:00:00+05:00');
  });

  test('a waiting task stands in the backlog and counts in its epic', () {
    final waiting = _item(11, status: 'waiting');
    expect(
      TrackerPlacing.of(_list([waiting])).shelfOf(waiting),
      TrackerShelf.backlog,
    );
  });

  test('a waiting task counts in its epic and its release, not done', () {
    final list = _list([
      _item(2, status: 'done', more: {'epic': 1, 'release': 9}),
      _item(3, status: 'waiting', more: {'epic': 1, 'release': 9}),
    ]);
    expect(list.epicCount(1), (done: 1, total: 2));
    expect(list.releaseCount(9), (done: 1, total: 2));
  });

  test('its feed says the notes of waiting in the window\'s words', () {
    String said(String note) =>
        trackerNoted(ru, note, epic: false, stageName: (key) => 'Приёмка');
    expect(
      said('waits on #10 and #12 by app'),
      'сессия app поставила задачу ждать #10 и #12',
    );
    expect(
      said("waits on #10 by app on the owner's word: пусть ждёт #10"),
      'сессия app поставила задачу ждать #10 по словам владельца: '
      '«пусть ждёт #10»',
    );
    expect(
      said('waits on #10, #12 and #14 by the owner'),
      'владелец поставил задачу ждать #10, #12 и #14',
    );
    expect(said('wait lifted by the owner'), 'владелец снял ожидание');
    // A session's (task 668).
    expect(
      said("wait lifted by app: not on the owner's word: #10 не нужна"),
      "сессия app сняла ожидание: not on the owner's word: #10 не нужна",
    );
    expect(
      said("wait lifted by app on the owner's word: #2 больше не ждёт"),
      'сессия app сняла ожидание по словам владельца: «#2 больше не ждёт»',
    );
    expect(said('#10 done'), 'задача #10 готова');
    expect(said('#10 dropped'), 'задача #10 снята');
    expect(said('#10 removed'), 'задача #10 удалена');
    expect(
      said('waiting over: you may go on at stage acceptance'),
      'ожидание кончилось: можно продолжать с этапа «Приёмка»',
    );
    expect(
      said('waiting over: you may go on'),
      'ожидание кончилось: можно продолжать',
    );
    expect(trackerNoted(en, '#10 done', epic: false), 'task #10 is done');
  });

  test('its pill names what it waits on, in both languages', () {
    expect(
      trackerPillWords(en, TrackerStatus.waiting, waits: [10, 12]),
      'WAITS #10, #12',
    );
    expect(
      trackerPillWords(ru, TrackerStatus.waiting, waits: [10]),
      'ЖДЁТ #10',
    );
    expect(trackerPillWords(ru, TrackerStatus.waiting), 'ЖДЁТ');
    expect(
      trackerPillWords(en, TrackerStatus.waiting, waits: [1, 2, 3, 4, 5]),
      'WAITS #1, #2, #3 +2',
    );
  });

  test(
    'the card offers «Waits on…» to a task not closed and not waiting, '
    'and a waiting one is lifted, deferred, closed or set to wait on others',
    () {
      expect(trackerOwnersStatusesFrom(TrackerStatus.working), [
        TrackerStatus.open,
        TrackerStatus.deferred,
        TrackerStatus.returned,
        TrackerStatus.done,
        TrackerStatus.dropped,
        TrackerStatus.waiting,
      ]);
      // «Waits on…» again changes the list in one change, never opened in
      // between (the codex review of task 135, finding M8).
      expect(trackerOwnersStatusesFrom(TrackerStatus.waiting), [
        TrackerStatus.open,
        TrackerStatus.deferred,
        TrackerStatus.done,
        TrackerStatus.dropped,
        TrackerStatus.waiting,
      ]);
      expect(
        trackerOwnersStatusesFrom(TrackerStatus.done),
        isNot(contains(TrackerStatus.waiting)),
      );
      expect(
        trackerOwnersStatusWords(ru, TrackerStatus.waiting, TrackerStatus.open),
        'Снять ожидание',
      );
      expect(
        trackerOwnersStatusWords(ru, TrackerStatus.open, TrackerStatus.waiting),
        'Ждёт…',
      );
    },
  );

  testWidgets('a long list of waits gives way before the stage in a narrow '
      'pill', (tester) async {
    final waits = [for (var number = 1; number <= 20; number++) number];
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 240,
            child: Builder(
              builder: (context) => Row(
                children: [
                  Flexible(
                    child: TrackerPill.status(
                      Theme.of(context),
                      en,
                      TrackerStatus.waiting,
                      stage: 'Acceptance',
                      waits: waits,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      tester.takeException(),
      isNull,
      reason:
          'the codex review of task '
          '135, finding M3',
    );
  });

  test('the field takes numbers with #, commas and spaces, each once', () {
    expect(trackerWaitNumbers('10, 12'), [10, 12]);
    expect(trackerWaitNumbers('#10 #12 10'), [10, 12]);
    expect(trackerWaitNumbers(''), isEmpty);
    expect(trackerWaitNumbers('10, двенадцать'), isNull);
    expect(trackerWaitNumbers('0'), isNull);
  });

  test('a woken task calls the owner in the In progress block, until a '
      'session takes it', () {
    final woke = {'woke': '2026-12-06T10:00:00+05:00'};
    final items = [
      _item(2, status: 'working'),
      _item(3, more: woke),
      _item(4, status: 'review'),
      _item(5),
      _item(6, status: 'working', more: {...woke, 'session': 'claude A'}),
    ];
    List<int> numbers(List<TrackerItem> items) => [
      for (final item in items) item.number,
    ];

    expect(numbers(trackerWorkingItems(_list(items), waitingOnly: true)), [
      3,
      4,
    ]);
    expect(trackerMayGoOn(items[1]), isTrue);
    expect(trackerMayGoOn(items[4]), isFalse, reason: 'taken');
  });

  test('set_waits and looked_at go as the helper reads them', () {
    expect(const TrackerSetWaits(number: 11, waits: [10]).toJson(), {
      'kind': 'set_waits',
      'number': 11,
      'waits': [10],
    });
    expect(const TrackerLookedAt(number: 11).toJson(), {
      'kind': 'looked_at',
      'number': 11,
    });
  });
}
