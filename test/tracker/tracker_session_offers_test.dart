import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_session_offers.dart';

// The offers a session's Conversation lists under its prompt (task 219):
// which, in what order, and their notes read from the items' feeds.

const _project = '/Users/owner/dev/app';

Map<String, Object?> _item(
  int number, {
  String? folder,
  bool isEpic = false,
  List<(int, String)> offers = const [],
  String stamp = 's1',
  String? session,
}) => {
  'number': number,
  'folder': folder ?? '$number-task',
  'is_epic': isEpic,
  'epic': null,
  'title': 'Task $number',
  'status': isEpic ? null : 'working',
  'order': 1024 * number,
  'created': '2026-12-06T10:00:00+05:00',
  'closed': null,
  'entries': 0,
  'images': 0,
  'header_broken': false,
  'duplicate': false,
  'stamp': stamp,
  'session': ?session,
  'offers': [
    for (final (number, state) in offers) {'number': number, 'state': state},
  ],
};

TrackerList _list(
  List<Map<String, Object?>> items, {
  List<Map<String, Object?>> routines = const [],
}) => TrackerList.fromJson({
  'project': _project,
  'exists': true,
  'revision': 1,
  'items': items,
  'aliases': <String, Object?>{},
  'notes': null,
  'routines': routines,
});

String _tab(int number) => trackerTabPath(_project, TrackerNumber(number));

TrackerTask _feed(int number, List<String> notes) => TrackerTask.fromJson({
  'item': _item(number),
  'folder': '/tmp/$number-task',
  'body': 'The request.',
  'entries': [
    for (final text in notes)
      {'at': '2026-12-06 10:10', 'author': 'note', 'text': text},
  ],
  'files': <Object?>[],
});

List<(int, int)> _numbers(List<SessionOffer> offers) => [
  for (final offer in offers) (offer.item.number!, offer.offer),
];

void main() {
  // Epic 7 with tasks 8 and 9 in it, the epic's own offer, task 8 of
  // another session, task 9 the session's too; epic 20 with task 21 in it
  // that is not the session's; task 30 loose.
  final list = _list([
    _item(7, folder: '7-epic', isEpic: true, offers: [(1, 'open')]),
    _item(
      9,
      folder: '7-epic/9-task',
      offers: [(2, 'open'), (1, 'open'), (3, 'drop')],
    ),
    _item(
      8,
      folder: '7-epic/8-task',
      session: 'another',
      offers: [(1, 'open'), (2, 'task'), (3, 'fix')],
    ),
    _item(20, folder: '20-epic', isEpic: true),
    _item(21, folder: '20-epic/21-task', offers: [(1, 'open')]),
    _item(30, offers: [(1, 'open')]),
    _item(31, offers: [(1, 'task')]),
  ]);
  TrackerList? listOf(String project) => project == _project ? list : null;

  test('the tasks a session holds give their open offers, by number; the '
      'decided give none', () {
    expect(
      _numbers(trackerSessionOffers(listOf: listOf, held: [_tab(31), _tab(9)])),
      [(9, 1), (9, 2)],
    );
  });

  test('the epic it leads gives its own and those of each live task in it, '
      'another session\'s too, in the list\'s order; not another epic\'s '
      'nor a loose one\'s', () {
    expect(_numbers(trackerSessionOffers(listOf: listOf, held: [_tab(7)])), [
      (7, 1),
      (9, 1),
      (9, 2),
      (8, 1),
    ]);
  });

  test('a task it holds in the epic it leads counts once, where it came '
      'first; the tabs keep their order', () {
    expect(
      _numbers(
        trackerSessionOffers(
          listOf: listOf,
          held: [_tab(30), _tab(9), _tab(7), 'notes.md'],
        ),
      ),
      [(30, 1), (9, 1), (9, 2), (7, 1), (8, 1)],
    );
  });

  test('a list not read, or an item not in it, gives none', () {
    expect(trackerSessionOffers(listOf: (_) => null, held: [_tab(7)]), isEmpty);
    expect(trackerSessionOffers(listOf: listOf, held: [_tab(99)]), isEmpty);
  });

  test('an offer names its item, its title and its stamp; with its feed '
      'unread it has no note, and as many are counted', () {
    final offers = trackerSessionOffers(listOf: listOf, held: [_tab(30)]);
    expect(offers.single.project, _project);
    expect(offers.single.itemTitle, 'Task 30');
    expect(offers.single.stamp, 's1');
    expect(offers.single.note, isNull);
    expect(offers.single.key, (
      project: _project,
      item: TrackerNumber(30),
      offer: 1,
    ));
  });

  // Task 267: one list of all that waits for the owner.
  group('questions, findings and the acceptance', () {
    Map<String, Object?> handed(
      int number,
      List<(int, String)> offers, {
      String status = 'review',
    }) => {
      ..._item(number, offers: offers, session: 'claude a1'),
      'status': status,
      'stage': 'design',
      'entered': ['design'],
      'marked': true,
      'wait_since': 4,
    };
    TrackerList listed(List<Map<String, Object?>> items) =>
        TrackerList.fromJson({
          'project': _project,
          'exists': true,
          'revision': 1,
          'items': items,
          'aliases': <String, Object?>{},
          'notes': null,
          'workflow': {
            'origin': 'standard',
            'problems': <Object?>[],
            'cycles': {
              'task': [
                {'id': 'design', 'name': 'Design', 'gate': true},
                {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
              ],
            },
          },
        });
    List<SessionOffer> of(TrackerList list, List<int> held) =>
        trackerSessionOffers(
          listOf: (_) => list,
          held: [for (final number in held) _tab(number)],
          nameOf: (item) => item.session == 'claude a1' ? 'saqlume' : null,
        );

    test('an item\'s questions, then its findings, then its acceptance', () {
      final offers = of(
        listed([
          handed(50, [
            (1, 'open'),
            (4, 'ask'),
            (2, 'may'),
            (3, 'answered'),
            (5, 'lapsed'),
          ]),
          handed(51, [(1, 'ask')], status: 'working'),
        ]),
        [50, 51],
      );
      expect(
        [
          for (final offer in offers)
            (offer.item.number, offer.offer, offer.kind),
        ],
        [
          (50, 2, SessionOfferKind.question),
          (50, 4, SessionOfferKind.question),
          (50, 1, SessionOfferKind.finding),
          (50, 0, SessionOfferKind.acceptance),
          (51, 1, SessionOfferKind.question),
        ],
      );
      expect(
        [for (final offer in offers) offer.optional],
        [true, false, false, false, false],
      );
      final acceptance = offers[3];
      expect(acceptance.by, 'saqlume');
      expect(acceptance.actions!.held, isTrue);
      expect(acceptance.actions!.asked, [4]);
    });

    test('the acceptance alone is listed too, and reads no feed', () async {
      final list = listed([handed(50, const [])]);
      final offers = of(list, [50]);
      expect(offers.single.kind, SessionOfferKind.acceptance);
      final reads = <int>[];
      final notes = TrackerOfferNotes((project, ref) async {
        final number = ref.number!;
        reads.add(number);
        return _feed(number, const []);
      });
      addTearDown(notes.dispose);
      notes.want(offers, listOf: (_) => list);
      await pumpEventQueue();
      expect(reads, isEmpty);
    });

    test('a question is read from its feed as a finding is', () async {
      final list = listed([
        handed(50, [(1, 'open'), (2, 'ask')]),
      ]);
      final notes = TrackerOfferNotes(
        (project, ref) async => _feed(ref.number!, const [
          'offer 1 by saqlume: A finding\n\nIts text.',
          'question 2 by saqlume: Which?\noption: This\noption: That',
        ]),
      );
      addTearDown(notes.dispose);
      notes.want(of(list, [50]), listOf: (_) => list);
      await pumpEventQueue();
      expect(notes.of(_project, TrackerNumber(50), 1)!.title, 'A finding');
      expect(notes.questionOf(_project, TrackerNumber(50), 2)!.options, [
        'This',
        'That',
      ]);
      expect(notes.of(_project, TrackerNumber(50), 2), isNull);
    });
  });

  group('the notes', () {
    test('read an item\'s feed once for its stamp, again for another; give '
        'each offer its note; tell the listeners', () async {
      final reads = <int>[];
      final notes = TrackerOfferNotes((project, ref) async {
        final number = ref.number!;
        reads.add(number);
        return _feed(number, [
          'offer 1 by claude app: The parser drops tabs\n'
              'recommend: drop: Not ours.\n'
              '\n'
              'It loses them.',
        ]);
      });
      addTearDown(notes.dispose);
      var told = 0;
      notes.addListener(() => told++);
      List<SessionOffer> offers() =>
          trackerSessionOffers(listOf: listOf, held: [_tab(30)], notes: notes);
      notes.want(offers());
      expect(offers().single.note, isNull);
      await pumpEventQueue();
      expect(reads, [30]);
      expect(told, 1);
      final note = offers().single.note!;
      expect(note.title, 'The parser drops tabs');
      expect(note.by, 'claude app');
      expect(note.text, 'It loses them.');
      expect(note.advice?.decision, TrackerOfferDecision.drop);
      notes.want(offers());
      await pumpEventQueue();
      expect(reads, [30], reason: 'the same stamp reads nothing');
      notes.want([
        const SessionOffer(
          project: _project,
          item: TrackerNumber(30),
          itemTitle: 'Task 30',
          offer: 1,
          stamp: 's2',
        ),
      ]);
      await pumpEventQueue();
      expect(reads, [30, 30]);
    });

    test('one read an item at a time', () async {
      final reads = <Completer<TrackerTask>>[];
      final notes = TrackerOfferNotes((project, number) {
        final read = Completer<TrackerTask>();
        reads.add(read);
        return read.future;
      });
      addTearDown(notes.dispose);
      SessionOffer at(String stamp) => SessionOffer(
        project: _project,
        item: TrackerNumber(30),
        itemTitle: 'Task 30',
        offer: 1,
        stamp: stamp,
      );
      notes.want([at('s1')]);
      await pumpEventQueue();
      notes
        ..want([at('s1')])
        ..want([at('s2')]);
      await pumpEventQueue();
      expect(reads, hasLength(1));
      reads.single.complete(_feed(30, const []));
      await pumpEventQueue();
      // Read for s1: s2 is read at the next ask.
      notes.want([at('s2')]);
      await pumpEventQueue();
      expect(reads, hasLength(2));
    });

    test('a feed that does not read keeps what was read, and is not read '
        'again till the next stamp', () async {
      var fails = false;
      var reads = 0;
      final notes = TrackerOfferNotes((project, ref) async {
        final number = ref.number!;
        reads++;
        if (fails) throw StateError('gone');
        return _feed(number, ['offer 1 by claude app: Read once\n\nText.']);
      });
      addTearDown(notes.dispose);
      SessionOffer at(String stamp) => SessionOffer(
        project: _project,
        item: TrackerNumber(30),
        itemTitle: 'Task 30',
        offer: 1,
        stamp: stamp,
      );
      notes.want([at('s1')]);
      await pumpEventQueue();
      fails = true;
      notes.want([at('s2')]);
      await pumpEventQueue();
      expect(reads, 2);
      expect(notes.of(_project, TrackerNumber(30), 1)?.title, 'Read once');
      notes.want([at('s2')]);
      await pumpEventQueue();
      expect(reads, 2);
    });

    test('an item no offer is of any more is forgotten', () async {
      final notes = TrackerOfferNotes(
        (project, ref) async =>
            _feed(ref.number!, ['offer 1 by claude app: Gone\n\nText.']),
      );
      addTearDown(notes.dispose);
      notes.want([
        const SessionOffer(
          project: _project,
          item: TrackerNumber(30),
          itemTitle: 'Task 30',
          offer: 1,
        ),
      ]);
      await pumpEventQueue();
      expect(notes.of(_project, TrackerNumber(30), 1), isNotNull);
      notes.want(const []);
      expect(notes.of(_project, TrackerNumber(30), 1), isNull);
    });

    test('another Conversation\'s are kept while their items have open '
        'offers; gone with the last', () async {
      final notes = TrackerOfferNotes(
        (project, ref) async =>
            _feed(ref.number!, ['offer 1 by claude app: Kept\n\nText.']),
      );
      addTearDown(notes.dispose);
      notes.want(trackerSessionOffers(listOf: listOf, held: [_tab(30)]));
      await pumpEventQueue();
      // Another session's Conversation asks for its own.
      notes.want(
        trackerSessionOffers(listOf: listOf, held: [_tab(9)]),
        listOf: listOf,
      );
      expect(notes.of(_project, TrackerNumber(30), 1)?.title, 'Kept');
      final decided = _list([
        _item(30, offers: [(1, 'drop')]),
      ]);
      notes.want(const [], listOf: (_) => decided);
      expect(notes.of(_project, TrackerNumber(30), 1), isNull);
    });
  });

  // Task 334, finding 9 of the design's review: a session that proposed an
  // edit holds no task, and finds it by the list's row, no feed read.
  group("a session's edits of periodic tasks", () {
    // A routine by its key, apart from the items (task 426).
    Map<String, Object?> routine(
      String key, {
      String state = 'edit',
      String? session = 'claude a1',
    }) => {
      ..._item(0, folder: 'routines/$key', offers: [(1, state)]),
      'key': key,
      'title': 'Routine $key',
      'status': null,
      'is_routine': true,
      'routine': {
        'status': 'open',
        'runner': 'agent',
        'edit_open': {'number': 1, 'session': ?session, 'title': 'Later'},
      },
    };

    test('its own waiting edits are listed, held or not; another\'s, one '
        'decided and one of no session are not', () {
      final list = _list(
        const [],
        routines: [
          routine('mail'),
          routine('chat', session: 'claude b2'),
          routine('news', state: 'accepted'),
          routine('logs', session: null),
        ],
      );
      final offers = trackerSessionOffers(
        listOf: (_) => list,
        held: const [],
        editsIn: list,
        proposed: (holder) => holder == 'claude a1',
      );
      expect(
        [for (final offer in offers) (offer.item, offer.offer)],
        [(const TrackerRoutineKey('mail'), 1)],
      );
      final edit = offers.single;
      expect(edit.kind, SessionOfferKind.edit);
      expect(edit.reason, 'Later');
      expect(edit.edit, isNull, reason: 'its feed is not read');
      expect(
        trackerSessionOffers(listOf: (_) => list, held: const []),
        isEmpty,
        reason: 'no list of edits is given',
      );
    });

    test('its note and whether it is stale are read from the feed', () async {
      final list = _list(const [], routines: [routine('mail')]);
      List<SessionOffer> offers(TrackerOfferNotes? notes) =>
          trackerSessionOffers(
            listOf: (_) => list,
            held: const [],
            notes: notes,
            editsIn: list,
            proposed: (holder) => holder == 'claude a1',
          );
      final notes = TrackerOfferNotes(
        (project, ref) async => TrackerTask.fromJson({
          'item': routine(ref.key!),
          'folder': '/tmp/routines/${ref.key}',
          'body': '',
          'entries': [
            {
              'at': '2026-12-14 10:00',
              'author': 'note',
              'text':
                  'edit 1 by sq-@mail: later\nbase: b1\n'
                  'set rule: "every 30m" → "daily 09:00"',
            },
          ],
          'files': <Object?>[],
          'edits': [
            {'number': 1, 'state': 'edit', 'stale': true},
          ],
        }),
      );
      addTearDown(notes.dispose);
      notes.want(offers(notes), listOf: (_) => list);
      await pumpEventQueue();
      final read = offers(notes).single;
      expect(read.edit?.base, 'b1');
      expect(read.editStale, isTrue);
    });
  });
}
