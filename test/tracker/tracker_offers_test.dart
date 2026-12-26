import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/session_words.dart' show recommendedSign;
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_inline.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_card.dart';
import 'package:saqlume/tracker/tracker_directory.dart';
import 'package:saqlume/tracker/tracker_feed.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_numbers.dart';
import 'package:saqlume/tracker/tracker_offers.dart';
import 'package:saqlume/tracker/tracker_page.dart';
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_stage_actions.dart';
import 'package:saqlume/tracker/tracker_task_view.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_sessions_fakes.dart';

// The offers sessions make the owner (task 167), as the window reads, draws
// and decides them, and the closes they hold.

const _project = '/Users/owner/dev/app';

const _offer =
    'offer 1 by claude app: The parser drops tabs\n'
    '\n'
    'The header loses its tabs. Not this task: the importer does it.';

const _offerInto =
    'offer 2 by claude app: The pty leaks a descriptor\n'
    'into: /Users/owner/dev/flutter_pty\n'
    '\n'
    'A closed pty keeps its descriptor.';

/// Offer 1 with the session's recommendation and its reason (task 185).
const _offerAdvised =
    'offer 1 by claude app: The parser drops tabs\n'
    'recommend: task: Its own requirements, not this task\'s.\n'
    '\n'
    'The header loses its tabs. Not this task: the importer does it.';

/// Offer 1 with its judge's verdict and recommendation (task 266).
const _offerJudged =
    'offer 1 by claude app: The parser drops tabs\n'
    'recommend: task: Its own requirements, not this task\'s.\n'
    'verdict: A defect, the code bears it out.\n'
    '\n'
    'The header loses its tabs. Not this task: the importer does it.';

/// Offer 1 with the last decision recommended: its star makes the row of
/// presses the longest.
const _offerAdvisedDrop =
    'offer 1 by claude app: The parser drops tabs\n'
    'recommend: drop: The importer does it.\n'
    '\n'
    'The header loses its tabs. Not this task: the importer does it.';

/// Offer 2 into another project, recommended with no reason.
const _offerIntoAdvised =
    'offer 2 by claude app: The pty leaks a descriptor\n'
    'into: /Users/owner/dev/flutter_pty\n'
    'recommend: drop\n'
    '\n'
    'A closed pty keeps its descriptor.';

final _links = ConsoleLinks(
  opener: _Opener(),
  home: '/tmp',
  hostNames: const {},
  note: (_) {},
  beep: () {},
);

final class _Opener implements LinkOpener {
  @override
  Future<bool> open(Uri target) async => true;

  @override
  Future<bool> select(String path) async => true;
}

const _workflow = <String, Object?>{
  'origin': 'standard',
  'problems': <Object?>[],
  'cycles': {
    'task': [
      {'id': 'build', 'name': 'Build'},
      {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
    ],
    'epic': [
      {'id': 'plan', 'name': 'Plan', 'gate': true},
    ],
    'release': [
      {'id': 'changes', 'name': 'Changes'},
    ],
  },
};

Map<String, Object?> _itemJson(
  int number, {
  String status = 'review',
  bool isEpic = false,
  String? folder,
  Map<String, Object?> more = const {},
}) => {
  'number': number,
  'folder': folder ?? '$number-task',
  'is_epic': isEpic,
  'epic': null,
  'title': 'Task $number',
  'status': isEpic ? null : status,
  'order': 1024 * number,
  'created': '2026-12-06T10:00:00+05:00',
  'closed': null,
  'entries': 0,
  'images': 0,
  'header_broken': false,
  'duplicate': false,
  ...more,
};

/// Task 13 on review at its last stage, its offers as [offers] says them.
Map<String, Object?> _task13({
  List<Map<String, Object?>> offers = const [
    {'number': 1, 'state': 'open'},
  ],
}) => _itemJson(
  13,
  more: {
    'stage': 'acceptance',
    'entered': ['build', 'acceptance'],
    'marked': true,
    'wait_since': 4,
    'offers': offers,
  },
);

Map<String, Object?> _list(List<Map<String, Object?>> items, {int rev = 1}) => {
  'project': _project,
  'exists': true,
  'revision': rev,
  'items': items,
  'aliases': <String, Object?>{},
  'notes': null,
  'workflow': _workflow,
};

TrackerList _trackerList(List<Map<String, Object?>> items) =>
    TrackerList.fromJson(_list(items));

TrackerTask _taskOf(
  Map<String, Object?> item,
  List<Map<String, Object?>> entries,
) => TrackerTask.fromJson({
  'item': item,
  'folder': '/tmp/13-task',
  'body': 'The request.',
  'entries': entries,
  'files': <Object?>[],
});

Map<String, Object?> _note(String text, {String at = '2026-12-06 10:10'}) => {
  'at': at,
  'author': 'note',
  'text': text,
};

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final ru = lookupAppLocalizations(const Locale('ru'));

  group('reading', () {
    test(
      'an item reads its offers; an unknown state is open, none is none',
      () {
        final item = TrackerItem.fromJson(
          _itemJson(
            13,
            more: {
              'offers': [
                {'number': 1, 'state': 'open'},
                {'number': 2, 'state': 'task'},
                {'number': 3, 'state': 'fix'},
                {'number': 4, 'state': 'drop'},
                {'number': 5, 'state': 'later'},
              ],
            },
          ),
        );
        expect(item.offers.map((offer) => offer.state), [
          TrackerOfferState.open,
          TrackerOfferState.task,
          TrackerOfferState.fix,
          TrackerOfferState.drop,
          TrackerOfferState.open,
        ]);
        expect(item.openOffers, [1, 5]);
        expect(item.offerState(2), TrackerOfferState.task);
        expect(item.offerState(9), isNull);
        final none = TrackerItem.fromJson(_itemJson(14));
        expect(none.offers, isEmpty);
        expect(none.openOffers, isEmpty);
      },
    );

    test(
      'an offer note reads its number, session, title, project and text',
      () {
        final offer = trackerOfferOf(_offer)!;
        expect(offer.number, 1);
        expect(offer.by, 'claude app');
        expect(offer.title, 'The parser drops tabs');
        expect(offer.project, isNull);
        expect(offer.text, startsWith('The header loses its tabs.'));
        final into = trackerOfferOf(_offerInto)!;
        expect(into.number, 2);
        expect(into.project, '/Users/owner/dev/flutter_pty');
        expect(into.text, 'A closed pty keeps its descriptor.');
        expect(trackerOfferOf('taken by claude app'), isNull);
        expect(offer.advice, isNull);
        expect(into.advice, isNull);
      },
    );

    test('an offer note reads the session\'s recommendation, its reason '
        'apart, and keeps its line out of the text (task 185)', () {
      final offer = trackerOfferOf(_offerAdvised)!;
      expect(offer.advice?.decision, TrackerOfferDecision.task);
      expect(offer.advice?.reason, 'Its own requirements, not this task\'s.');
      expect(offer.text, startsWith('The header loses its tabs.'));
      expect(offer.project, isNull);
      final into = trackerOfferOf(_offerIntoAdvised)!;
      expect(into.project, '/Users/owner/dev/flutter_pty');
      expect(into.advice?.decision, TrackerOfferDecision.drop);
      expect(into.advice?.reason, isNull);
      expect(into.text, 'A closed pty keeps its descriptor.');
      // A word the window does not know is no recommendation, and its line
      // is not the text's.
      for (final word in ['maybe', 'open', '']) {
        final unknown = trackerOfferOf(
          'offer 3 by claude app: T\nrecommend: $word\n\nX.',
        )!;
        expect(unknown.advice, isNull, reason: word);
        expect(unknown.text, 'X.', reason: word);
      }
      // After the blank line it is the text.
      final late = trackerOfferOf(
        'offer 3 by claude app: T\n\nrecommend: fix\nX.',
      )!;
      expect(late.advice, isNull);
      expect(late.text, 'recommend: fix\nX.');
    });

    test('an offer note reads its judge\'s verdict, and whose the '
        'recommendation is (task 266)', () {
      final offer = trackerOfferOf(_offerJudged)!;
      expect(offer.verdict, 'A defect, the code bears it out.');
      expect(offer.advice?.decision, TrackerOfferDecision.task);
      expect(offer.advice?.reason, 'Its own requirements, not this task\'s.');
      expect(offer.advice?.judged, isTrue);
      expect(offer.text, startsWith('The header loses its tabs.'));
      // An offer from before the verdicts: the session's own advice.
      expect(trackerOfferOf(_offerAdvised)!.verdict, isNull);
      expect(trackerOfferOf(_offerAdvised)!.advice?.judged, isFalse);
      // An empty one is none, and after the blank line it is the text.
      final empty = trackerOfferOf(
        'offer 3 by claude app: T\nrecommend: fix\nverdict: \n\nX.',
      )!;
      expect(empty.verdict, isNull);
      expect(empty.advice?.judged, isFalse);
      expect(empty.text, 'X.');
      final late = trackerOfferOf(
        'offer 3 by claude app: T\nrecommend: fix\n\nverdict: mine\nX.',
      )!;
      expect(late.verdict, isNull);
      expect(late.text, 'verdict: mine\nX.');
    });

    test('a decision note reads each decision', () {
      expect(trackerOfferDecidedOf('offer 1 decided by the owner: task #21'), (
        offer: 1,
        decision: TrackerOfferDecision.task,
        task: 21,
        project: null,
      ));
      expect(
        trackerOfferDecidedOf(
          'offer 2 decided by the owner: task #4 in /Users/owner/dev/pty\n',
        ),
        (
          offer: 2,
          decision: TrackerOfferDecision.task,
          task: 4,
          project: '/Users/owner/dev/pty',
        ),
      );
      expect(
        trackerOfferDecidedOf('offer 3 decided by the owner: fix it here')
            ?.decision,
        TrackerOfferDecision.fix,
      );
      expect(
        trackerOfferDecidedOf('offer 3 decided by the owner: dropped')
            ?.decision,
        TrackerOfferDecision.drop,
      );
      expect(
        trackerOfferDecidedOf('offer 3 decided by a session: dropped'),
        isNull,
      );
      // A session's decision on the owner's words is its note beside the
      // decision, no decision itself (task 204).
      expect(
        trackerOfferDecidedOf(
          "offer 1 decided by the owner on the owner's word: task #2",
        ),
        isNull,
      );
    });

    test('decision notes are said in the window\'s words', () {
      String said(AppLocalizations words, String text) =>
          trackerNoted(words, text, epic: false);
      expect(
        said(en, 'offer 1 decided by the owner: task #21'),
        'the owner made task #21 of finding 1',
      );
      expect(
        said(ru, 'offer 1 decided by the owner: task #21'),
        'владелец завёл из находки 1 задачу #21',
      );
      expect(
        said(ru, 'offer 2 decided by the owner: task #4 in /Users/o/dev/pty'),
        'владелец завёл из находки 2 задачу pty#4',
      );
      expect(
        said(ru, 'offer 3 decided by the owner: fix it here'),
        'владелец решил исправить находку 3 в этой задаче',
      );
      expect(
        said(en, 'offer 3 decided by the owner: dropped'),
        'the owner dropped finding 3',
      );
      expect(
        said(
          ru,
          "offer 1 decided by app on the owner's word: 1 заводи задачей",
        ),
        'сессия app решила находку 1 задачей по словам владельца: '
        '«1 заводи задачей»',
      );
      expect(
        said(en, "offer 2 decided by the owner on the owner's word: заводи"),
        "session the owner made finding 2 a task on the owner's words: "
        '“заводи”',
      );
      expect(
        said(ru, 'added from offer 1 of #13 by the owner'),
        'задачу завёл владелец из находки 1 задачи #13',
      );
    });

    test('a task made of an offer of another project names that project', () {
      expect(
        trackerAddedFromOfferOf(
          'added from offer 2 of #7 in /Users/o/dev/pty by the owner\n',
        ),
        (offer: 2, task: 7, project: '/Users/o/dev/pty'),
      );
      expect(
        trackerNoted(
          ru,
          'added from offer 2 of #7 in /Users/o/dev/pty by the owner',
          epic: false,
        ),
        'задачу завёл владелец из находки 2 задачи pty#7',
      );
      expect(
        trackerNoted(
          en,
          'added from offer 2 of #7 in /Users/o/dev/pty by the owner',
          epic: false,
        ),
        'the owner made the task of finding 2 of pty#7',
      );
    });

    // P3-2 of the review: a task made in another project whose decision
    // could not be written there says so.
    test('a task whose decision was not written says so', () {
      const note =
          'offer 2 of #7 in /Users/o/dev/pty was not decided: '
          'the offer is decided already';
      expect(trackerOfferNotDecidedOf('$note\n'), (
        offer: 2,
        task: 7,
        project: '/Users/o/dev/pty',
        reason: 'the offer is decided already',
      ));
      expect(
        trackerNoted(ru, note, epic: false),
        'решение по находке 2 задачи pty#7 не записалось: '
        'the offer is decided already',
      );
      expect(
        trackerNoted(en, note, epic: false),
        'the decision of finding 2 of pty#7 was not written: '
        'the offer is decided already',
      );
    });

    // P2-1 of codex's review: the helper writes the owner's words a session
    // made a task for later on as its first note, and the window says them
    // as it says a close on them.
    test('a task added on the owner\'s words says them, from this project '
        'and from another', () {
      expect(
        trackerNoted(
          ru,
          "added by claude app on the owner's word: заведи задачу на парсер\n",
          epic: false,
        ),
        'задачу завела сессия claude app по словам владельца: '
        '«заведи задачу на парсер»',
      );
      expect(
        trackerNoted(
          en,
          "added by claude app on the owner's word: make a task: the parser",
          epic: false,
        ),
        'session claude app added the task on the owner\'s words: '
        '“make a task: the parser”',
      );
      expect(
        trackerNoted(
          ru,
          'added from /Users/o/dev/app by claude app '
          "on the owner's word: и в pty заведи",
          epic: false,
        ),
        'задачу завела сессия claude app из проекта app по словам '
        'владельца: «и в pty заведи»',
      );
      expect(
        trackerNoted(
          en,
          'added from /Users/o/dev/app by claude app '
          "on the owner's word: line one\nline two",
          epic: false,
        ),
        en.todoTrackerNoteAddedFromQuoting(
          'claude app',
          'app',
          'line one\nline two',
        ),
      );
      // The plain ones stay as they were.
      expect(
        trackerNoted(ru, 'added by claude app', epic: false),
        ru.todoTrackerNoteAdded('task', 'claude app'),
      );
      expect(
        trackerNoted(
          ru,
          'added from /Users/o/dev/app by claude app',
          epic: false,
        ),
        ru.todoTrackerNoteAddedFrom('claude app', 'app'),
      );
    });

    test('decide_offer goes as the helper reads it', () {
      expect(
        const TrackerDecideOffer(
          number: 167,
          offer: 1,
          decision: TrackerOfferDecision.task,
        ).toJson(),
        {'kind': 'decide_offer', 'number': 167, 'offer': 1, 'decision': 'task'},
      );
      expect(
        const TrackerDecideOffer(
          number: 3,
          offer: 2,
          decision: TrackerOfferDecision.fix,
        ).toJson()['decision'],
        'fix',
      );
      expect(
        const TrackerDecideOffer(
          number: 3,
          offer: 2,
          decision: TrackerOfferDecision.drop,
        ).toJson()['decision'],
        'drop',
      );
    });
  });

  group('the page', () {
    TrackerPage pageOf(
      TrackerTask task, {
      bool readOnly = false,
      TrackerDirectory? directory,
    }) => trackerPage(
      task,
      directory: directory,
      words: en,
      columns: 80,
      pictureRows: (_, _) => 0,
      when: (at) => at,
      readOnly: readOnly,
    );

    test('an open offer is a card with its last line left for the buttons', () {
      final page = pageOf(_taskOf(_task13(), [_note(_offer)]));
      final entry = page.entries.single;
      expect(entry.offer, 1);
      expect(entry.offerOpen, isTrue);
      expect(page.text, contains('Finding 1 from claude app'));
      expect(page.text, contains('**The parser drops tabs**'));
      expect(page.text, contains('The header loses its tabs.'));
      expect(page.text, endsWith(trackerPictureFill));
    });

    test('an open offer\'s entry carries the session\'s recommendation, and '
        'its card shows no line of it (task 185)', () {
      final page = pageOf(_taskOf(_task13(), [_note(_offerAdvised)]));
      final entry = page.entries.single;
      expect(entry.offerAdvice?.decision, TrackerOfferDecision.task);
      expect(
        entry.offerAdvice?.reason,
        'Its own requirements, not this '
        'task\'s.',
      );
      expect(page.text, isNot(contains('recommend')));
      expect(
        pageOf(_taskOf(_task13(), [_note(_offer)])).entries.single.offerAdvice,
        isNull,
      );
    });

    test('an offer into another project says the project', () {
      final page = pageOf(
        _taskOf(
          _task13(
            offers: [
              {'number': 2, 'state': 'open'},
            ],
          ),
          [_note(_offerInto)],
        ),
      );
      expect(page.text, contains('For the project /Users/owner/dev/flutter'));
    });

    test('a decided offer says its decision, a task by a link, and offers no '
        'buttons', () {
      final page = pageOf(
        _taskOf(
          _task13(
            offers: [
              {'number': 1, 'state': 'task'},
            ],
          ),
          [
            _note(_offer),
            _note(
              'offer 1 decided by the owner: task #21',
              at: '2026-12-06 10:20',
            ),
          ],
        ),
      );
      final card = page.entries.first;
      expect(card.offer, 1);
      expect(card.offerOpen, isFalse);
      // `#21` as written, not escaped: the page's Markdown links it.
      expect(page.text, contains('Decided: task #21'));
      expect(page.text, contains('the owner made task \\#21 of finding 1'));
    });

    // Task 527: `my_pty#4`, a link by the project's path. Its folder may be
    // called as this project's own, whose number the rule of names would
    // take; and the notes are the window's words, escaped (its review).
    test('an offer decided into another project links the task there', () {
      final directory = TrackerDirectory.fromJson({
        'projects': [
          {
            'project': '/Users/o/dev/my_pty',
            'names': ['my_pty'],
            'numbers': [
              [1, 9],
            ],
            'routines': <String>[],
          },
          {
            'project': '/w/old (1)/my_pty',
            'names': ['my_pty'],
            'numbers': [
              [1, 9],
            ],
            'routines': <String>[],
          },
        ],
      });
      List<(String, String)> linksOf(
        List<Map<String, Object?>> entries, {
        TrackerDirectory? directory,
      }) {
        final task = _taskOf(
          _task13(
            offers: [
              {'number': 1, 'state': 'task'},
            ],
          ),
          entries,
        );
        final known = TrackerKnownNumbers(
          TrackerList.fromJson({
            'project': '/w/my_pty',
            'items': [_itemJson(4), _itemJson(7)],
          }),
          null,
          directory,
        );
        final doc = MdDoc.parse(
          pageOf(task, directory: directory).text,
          numbers: known.links,
        );
        return [
          for (var node = 0; node < doc.nodes.length; node++)
            for (final run in mdRuns(doc, node))
              if (run.target case final target?) (run.text, target),
        ];
      }

      for (final project in ['/Users/o/dev/my_pty', '/w/old (1)/my_pty']) {
        String to(int number) => trackerTaskAddress(number, project: project);
        final decided = [
          _note(_offer),
          _note('offer 1 decided by the owner: task #4 in $project'),
        ];
        expect(linksOf(decided, directory: directory), [
          ('my_pty#4', to(4)),
          ('my_pty#4', to(4)),
        ], reason: 'the card and the note');
        expect(trackerItemOfAddress(to(4)), (
          item: const TrackerNumber(4),
          project: project,
        ));
        expect(
          linksOf([
            _note('added from offer 2 of #7 in $project by the owner'),
            _note(
              'offer 2 of #7 in $project was not decided: '
              'the disk is full',
            ),
          ], directory: directory),
          [('my_pty#7', to(7)), ('my_pty#7', to(7))],
        );
        // A project the helper does not know, or a number it has not:
        // words, and never this project's own task.
        expect(linksOf(decided), isEmpty);
        expect(
          linksOf([
            _note('added from offer 2 of #10 in $project by the owner'),
          ], directory: directory),
          isEmpty,
        );
      }
    });

    test('an offer decided into another project names the task there', () {
      final page = pageOf(
        _taskOf(
          _task13(
            offers: [
              {'number': 1, 'state': 'task'},
            ],
          ),
          [
            _note(_offer),
            _note(
              'offer 1 decided by the owner: task #4 in /Users/o/dev/my_pty',
              at: '2026-12-06 10:20',
            ),
          ],
        ),
      );
      expect(page.text, contains(r'Decided: task my\_pty\#4'));
    });

    test(
      'a decided offer from a helper that says no offers reads its note',
      () {
        final item = _itemJson(13);
        final page = pageOf(
          _taskOf(item, [
            _note(_offer),
            _note(
              'offer 1 decided by the owner: dropped',
              at: '2026-12-06 11:00',
            ),
          ]),
        );
        expect(page.entries.first.offerOpen, isFalse);
        expect(page.text, contains('Decided: dropped'));
      },
    );

    // P3-4 of codex's review: the header is the helper's word on an offer;
    // the feed's notes say it only when the header says none.
    test('where the header and the feed differ, the buttons follow the '
        'header', () {
      final decidedInFeed = _taskOf(_task13(), [
        _note(_offer),
        _note('offer 1 decided by the owner: dropped', at: '2026-12-06 11:00'),
      ]);
      expect(
        trackerOffersOf(decidedInFeed).single.state,
        TrackerOfferState.open,
      );
      expect(pageOf(decidedInFeed).entries.first.offerOpen, isTrue);

      final decidedInHeader = _taskOf(
        _task13(
          offers: [
            {'number': 1, 'state': 'fix'},
          ],
        ),
        [_note(_offer)],
      );
      expect(
        trackerOffersOf(decidedInHeader).single.state,
        TrackerOfferState.fix,
      );
      expect(pageOf(decidedInHeader).entries.single.offerOpen, isFalse);
    });

    test('a feed read only offers no buttons on an open offer', () {
      final page = pageOf(_taskOf(_task13(), [_note(_offer)]), readOnly: true);
      expect(page.entries.single.offerOpen, isFalse);
    });
  });

  group('closes', () {
    test('done, dropped and the last stage\'s accept wait for open offers; '
        'another stage and a task with none do not', () {
      final list = _trackerList([_task13(), _itemJson(14)]);
      List<int> holding(TrackerChange change) => [
        for (final item in trackerOffersHolding(list, change)) item.number,
      ];
      expect(
        holding(const TrackerSetStatus(number: 13, status: TrackerStatus.done)),
        [13],
      );
      expect(
        holding(
          const TrackerSetStatus(number: 13, status: TrackerStatus.dropped),
        ),
        [13],
      );
      expect(
        holding(
          const TrackerAcceptStage(number: 13, stage: 'acceptance', since: 4),
        ),
        [13],
      );
      expect(
        holding(const TrackerAcceptStage(number: 13, stage: 'build', since: 4)),
        isEmpty,
      );
      expect(
        holding(
          const TrackerSetStatus(number: 13, status: TrackerStatus.deferred),
        ),
        isEmpty,
      );
      expect(
        holding(const TrackerSetStatus(number: 14, status: TrackerStatus.done)),
        isEmpty,
      );
    });

    test(
      'an epic\'s close waits for its own offers and its tasks\' on review',
      () {
        final open = [
          {'number': 1, 'state': 'open'},
        ];
        final list = _trackerList([
          _itemJson(3, isEpic: true, folder: '3-epic', more: {'offers': open}),
          _itemJson(4, folder: '3-epic/4-a', more: {'offers': open}),
          _itemJson(
            5,
            status: 'working',
            folder: '3-epic/5-b',
            more: {'offers': open},
          ),
          _itemJson(6, folder: '3-epic/6-c'),
        ]);
        expect(
          [
            for (final item in trackerOffersHolding(
              list,
              const TrackerSetStatus(number: 3, status: TrackerStatus.done),
            ))
              item.number,
          ],
          [3, 4],
        );
      },
    );

    test('the helper\'s refusal for open offers is said in the window\'s '
        'words; another stays the helper\'s', () {
      expect(
        trackerRefusalSaid(
          ru,
          const HelperProtocolException(
            'tracker_offers_open',
            'Task 13 has open offers: 1.',
          ),
        ),
        'Сначала реши каждую находку задачи: они ждут в её ленте.',
      );
      expect(
        trackerRefusalSaid(
          en,
          const HelperProtocolException('tracker_taken', 'Taken.'),
        ),
        'Taken.',
      );
    });
  });

  testWidgets('the pill counts the open offers, in both languages', (
    tester,
  ) async {
    Future<void> pill(Locale locale, TrackerItem item) => tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Center(
            child: TrackerOffersPill(count: trackerToDecide(item, null)),
          ),
        ),
      ),
    );
    final two = TrackerItem.fromJson(
      _task13(
        offers: [
          {'number': 1, 'state': 'open'},
          {'number': 2, 'state': 'drop'},
          {'number': 3, 'state': 'open'},
        ],
      ),
    );
    await pill(const Locale('en'), two);
    expect(find.text('TO DECIDE · 2'), findsOneWidget);
    await pill(const Locale('ru'), two);
    expect(find.text('ЖДУТ РЕШЕНИЯ · 2'), findsOneWidget);
    await pill(
      const Locale('ru'),
      TrackerItem.fromJson(_task13(offers: const [])),
    );
    expect(find.byType(TrackerPill), findsNothing);
  });

  // P3-3 of codex's review: an epic's own offers hold its close as well.
  testWidgets('an epic\'s card says its open offers', (tester) async {
    Future<void> card(Map<String, Object?> more) => tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 260,
              child: TrackerEpicCard(
                epic: TrackerItem.fromJson(
                  _itemJson(3, isEpic: true, folder: '3-epic', more: more),
                ),
                tasks: const [],
                count: (done: 0, total: 0),
                leadName: null,
                leadVendor: null,
              ),
            ),
          ),
        ),
      ),
    );
    await card({
      'offers': [
        {'number': 1, 'state': 'open'},
      ],
    });
    expect(
      find.descendant(
        of: _key('tracker-card-offers-pill'),
        matching: find.text('ЖДУТ РЕШЕНИЯ · 1'),
      ),
      findsOneWidget,
    );
    // Solid beside the state, which is solid too (task 499).
    expect(
      tester
          .widget<TrackerPill>(
            find.descendant(
              of: _key('tracker-card-offers-pill'),
              matching: find.byType(TrackerPill),
            ),
          )
          .onPlate,
      isTrue,
    );
    await card({
      'offers': [
        {'number': 1, 'state': 'task'},
      ],
    });
    expect(_key('tracker-card-offers-pill'), findsNothing);
  });

  group('the tab', () {
    late FakeHelper helper;

    setUp(() => helper = FakeHelper());

    List<Map<String, Object?>> changes() => [
      for (final request in helper.requests)
        if (request.type == 'tracker_change')
          (request.payload['change']! as Map).cast<String, Object?>(),
    ];

    /// The tab of task 13, its feed [entries], its row [item]; answers the
    /// book it reads.
    Future<TrackerBook> pumpTab(
      WidgetTester tester, {
      Map<String, Object?>? item,
      List<Map<String, Object?>>? entries,
      ValueChanged<int>? onOpenTask,
      Locale locale = const Locale('en'),
      List<Map<String, Object?>>? nearAccepts,
      List<Map<String, Object?>> others = const [],
      Map<String, Object?>? comments,
      ConsoleLinks? links,
    }) async {
      final row = item ?? _task13();
      helper.reply('tracker_list', _list([row, ...others]));
      helper.reply('tracker_task', {
        'item': row,
        'folder': '/tmp/13-task',
        'body': 'The request.',
        'entries': entries ?? [_note(_offer)],
        'files': <Object?>[],
        'near_accepts': ?nearAccepts,
        'line_comments': ?comments,
      });
      helper.reply('tracker_change', _list([row, ...others], rev: 2));
      final controller = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => DateTime.parse(fixedCapturedAt),
        ticker: noTicker,
      );
      addTearDown(controller.dispose);
      final book = TrackerBook(controller);
      addTearDown(book.dispose);
      await tester.runAsync(() async {
        await controller.start();
        await book.watch(_project);
        await pumpEventQueue();
      });
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: TrackerTaskView(
              project: _project,
              ref: TrackerNumber(row['number']! as int),
              book: book,
              links: links ?? _links,
              onOpenTask: onOpenTask,
              pasteFolder: '/tmp/tracker-offers-paste',
              epicTalk: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return book;
    }

    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
    }

    // The trial of task 167: a fix pressed in the window reached a session
    // waiting only as the helper's note, at its next tool call; the tab
    // gave the book no words to type it in.
    testWidgets('fix it here pressed in the tab is typed into the holder\'s '
        'console', (tester) async {
      final console = FakeSessionInput();
      final book = await pumpTab(
        tester,
        item: {..._task13(), 'session': 'claude a1'},
      );
      book.sessions = fakeSessions(inputs: {'claude a1': console});

      await tester.tap(_key('tracker-offer-fix-1'));
      await settle(tester);

      expect(changes().single.containsKey('delivered'), isFalse);
      expect(console.sent, [
        '$trackerToldMark${en.trackerToldOfferFix('task', 1, 13, 'Task 13')}',
      ]);
    });

    // Task 181: the holder heard of a fix alone, and told the owner a task
    // whose offer became a task for later could not close.
    testWidgets('a task for later pressed in the tab is typed into the '
        'holder\'s console with the task made', (tester) async {
      final console = FakeSessionInput();
      final book = await pumpTab(
        tester,
        item: {..._task13(), 'session': 'claude a1'},
        onOpenTask: (_) {},
      );
      book.sessions = fakeSessions(inputs: {'claude a1': console});
      helper.reply('tracker_change', {
        ..._list([
          {..._task13(), 'session': 'claude a1'},
        ], rev: 2),
        'task': 21,
      });

      await tester.tap(_key('tracker-offer-task-1'));
      await settle(tester);

      expect(changes().single.containsKey('delivered'), isFalse);
      expect(console.sent, [
        '$trackerToldMark'
            '${en.trackerToldOfferTask('task', 1, 13, 'Task 13', 21)}',
      ]);
    });

    // The owner, 2026-12-07: «кнопки нашёл, но найти их самостоятельно
    // не просто». The feed opens at its newest entry, the offer far up.
    List<Map<String, Object?>> longFeed() => [
      _note(_offer),
      for (var i = 0; i < 40; i++)
        {
          'at': '2026-12-06 11:${(i % 60).toString().padLeft(2, '0')}',
          'author': 'owner',
          'text': 'Line $i of a long talk\n\nMore of it, $i.',
        },
    ];

    testWidgets('the offers pill of the heading takes the feed to the first '
        'open offer, its decisions in sight', (tester) async {
      await pumpTab(tester, entries: longFeed());
      expect(_key('tracker-offer-task-1'), findsNothing);
      expect(_key('tracker-task-offers-pill'), findsOneWidget);

      await tester.tap(_key('tracker-task-offers-pill'));
      await tester.pumpAndSettle();

      expect(_key('tracker-offer-task-1').hitTestable(), findsOneWidget);
    });

    // The review of task 167, round 3, P1: the feed went to the offer's
    // first line, and the decisions on its last stayed out of sight.
    testWidgets('a long offer is taken to with its decisions in sight, and '
        'one pressed there goes', (tester) async {
      final long = [
        'offer 1 by sq-#13: A long one\n',
        for (var i = 0; i < 30; i++) 'Line $i of why the offer stands.\n',
      ].join('\n');
      await pumpTab(
        tester,
        entries: [
          for (var i = 0; i < 10; i++)
            {
              'at': '2026-12-06 09:0$i',
              'author': 'owner',
              'text': 'Before $i\n\nMore before $i.',
            },
          _note(long),
          ...longFeed().skip(1),
        ],
      );

      await tester.tap(_key('tracker-task-offers-pill'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-offer-drop-1').hitTestable());
      await settle(tester);

      expect(changes().single, {
        'kind': 'decide_offer',
        'number': 13,
        'offer': 1,
        'decision': 'drop',
        'delivered': false,
      });
    });

    // The review of task 167, round 3, P2-1: an ask that comes before the
    // read of its offer waits for that read, not spent on the page before.
    testWidgets('an ask before the read of its offer waits for the read', (
      tester,
    ) async {
      final book = await pumpTab(
        tester,
        item: _task13(offers: const []),
        entries: longFeed().skip(1).toList(),
      );
      final tab = trackerTabPath(_project, TrackerNumber(13));
      helper.hold('tracker_task');
      helper.reply('tracker_change', _list([_task13()], rev: 2));
      helper.reply('tracker_task', {
        'item': _task13(),
        'folder': '/tmp/13-task',
        'body': 'The request.',
        'entries': [_note(_offer), ...longFeed().skip(1)],
        'files': <Object?>[],
      });
      await tester.runAsync(
        () => book.change(
          _project,
          const TrackerComment(ref: TrackerNumber(13), text: 'Something'),
        ),
      );
      book.askOffers(tab);
      await settle(tester);
      expect(book.offersAsked(tab), isTrue, reason: 'the read is held');

      helper.letGo('tracker_task');
      await settle(tester);
      expect(_key('tracker-offer-task-1').hitTestable(), findsOneWidget);
      expect(book.offersAsked(tab), isFalse);
    });

    // P2-5: the first open one, past one decided, not the last.
    testWidgets('the pill goes to the first open offer, past a decided one', (
      tester,
    ) async {
      String offer(int number) =>
          'offer $number by claude app: Offer $number\n\nWhy $number stands.';
      List<Map<String, Object?>> talk(String at) => [
        for (var i = 0; i < 25; i++)
          {
            'at': '2026-12-06 $at:${i.toString().padLeft(2, '0')}',
            'author': 'owner',
            'text': 'Talk $at $i\n\nMore of it.',
          },
      ];
      await pumpTab(
        tester,
        item: _task13(
          offers: [
            {'number': 1, 'state': 'drop'},
            {'number': 2, 'state': 'open'},
            {'number': 3, 'state': 'open'},
          ],
        ),
        entries: [
          _note(offer(1)),
          ...talk('09'),
          _note(offer(2)),
          ...talk('10'),
          _note(offer(3)),
          ...talk('11'),
        ],
      );

      await tester.tap(_key('tracker-task-offers-pill'));
      await tester.pumpAndSettle();

      expect(_key('tracker-offer-task-2').hitTestable(), findsOneWidget);
      expect(_key('tracker-offer-task-3'), findsNothing);
      expect(_key('tracker-offer-task-1'), findsNothing);
    });

    // Task 382: the owner accepts a task, and has not sent what they wrote
    // on its changes.
    group('comments on the changes not sent', () {
      final dialog = _key('comments-first-dialog');
      Map<String, Object?> sent(int count, {int closed = 0}) => {
        'packets': [
          {'number': 1, 'id': 'p1', 'at': 1},
        ],
        'comments': [
          for (var number = 1; number <= count; number++)
            {
              'number': number,
              'id': 'c$number',
              'place': {
                'file': 'a.dart',
                'lines': {
                  'new': {'blob': 'b', 'from': number, 'to': number},
                },
                'code': ['+x'],
                'at': 1,
              },
              'thread': [
                {'packet': 1, 'text': 'Why?'},
              ],
              'closed': number <= closed,
            },
        ],
      };

      Future<TrackerBook> pumpDrafted(
        WidgetTester tester, {
        List<Map<String, Object?>> offers = const [],
      }) async {
        final book = await pumpTab(
          tester,
          item: _task13(offers: offers),
          comments: sent(3, closed: 1),
        );
        final drafts = book.lineDrafts(_project, 13);
        for (final text in ['Why?', 'And this?']) {
          final id = drafts.begin(comment: 2).id;
          drafts
            ..type(id, text)
            ..accept(id);
        }
        addTearDown(drafts.save);
        await tester.tap(_key('tracker-tab-stage-accept'));
        await settle(tester);
        return book;
      }

      testWidgets('are asked about first; Cancel keeps the stage', (
        tester,
      ) async {
        await pumpDrafted(tester);
        expect(dialog, findsOneWidget);
        expect(
          find.text('Accept #13 with 2 comments not sent?'),
          findsOneWidget,
        );
        expect(
          find.text(
            'The session has not seen them. 2 more were sent and are open.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text(en.stopCancel));
        await settle(tester);
        expect(dialog, findsNothing);
        expect(changes(), isEmpty);
      });

      testWidgets('stay when the stage is accepted without them, after the '
          'offers are decided', (tester) async {
        final book = await pumpDrafted(
          tester,
          offers: const [
            {'number': 1, 'state': 'open'},
          ],
        );
        expect(_key('tracker-offers-dialog'), findsNothing);
        await tester.tap(_key('comments-first-without'));
        await settle(tester);
        expect(_key('tracker-offers-dialog'), findsOneWidget);
        await tester.tap(_key('tracker-offer-dialog-13-1-drop'));
        await settle(tester);
        expect(
          [for (final change in changes()) change['kind']],
          ['decide_offer', 'accept_stage'],
        );
        expect(book.lineDrafts(_project, 13).ready, hasLength(2));
      });

      testWidgets('are sent, and the stage is not accepted; a refusal is '
          'said in the question', (tester) async {
        final book = await pumpDrafted(tester);
        helper.refuse(
          'tracker_change',
          code: 'tracker_write_failed',
          message: 'No room.',
        );
        await tester.tap(_key('comments-first-send'));
        await settle(tester);
        expect(dialog, findsOneWidget);
        expect(_key('comments-first-refused'), findsOneWidget);
        helper.stopRefusing('tracker_change');
        await tester.tap(_key('comments-first-send'));
        await settle(tester);
        expect(dialog, findsNothing);
        expect(
          {for (final change in changes()) change['kind']},
          {'line_comments'},
        );
        expect(book.lineDrafts(_project, 13).all, isEmpty);
      });

      testWidgets('those sent and open are counted beside «Accept», and hold '
          'nothing', (tester) async {
        await pumpTab(
          tester,
          item: _task13(offers: const []),
          comments: sent(3, closed: 1),
        );
        expect(
          tester.widget<Text>(_key('tracker-tab-open-comments')).data,
          '2 comments on the changes are open',
        );
        await tester.tap(_key('tracker-tab-stage-accept'));
        await settle(tester);
        expect(dialog, findsNothing);
        expect(changes().single['kind'], 'accept_stage');
      });
    });

    // P2-2: a tab closed before it showed the offers keeps no ask.
    testWidgets('a tab gone before it showed its offers keeps no ask', (
      tester,
    ) async {
      final book = await pumpTab(tester, entries: longFeed());
      final tab = trackerTabPath(_project, TrackerNumber(13));
      helper.hold('tracker_task');
      book.askOffers(tab);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(book.offersAsked(tab), isFalse);
      helper.letGo('tracker_task');
    });

    // P3-2: offers open whose notes are gone from the feed are decided in a
    // dialog of their own, no close after it.
    testWidgets('the pill of offers with no note in the feed decides them in '
        'a dialog', (tester) async {
      await pumpTab(tester, entries: longFeed().skip(1).toList());
      await tester.tap(_key('tracker-task-offers-pill'));
      await tester.pumpAndSettle();
      expect(_key('tracker-offers-dialog'), findsOneWidget);
      expect(find.text(en.trackerOffersTitle), findsOneWidget);
      await tester.tap(_key('tracker-offer-dialog-13-1-drop'));
      await settle(tester);
      expect(_key('tracker-offers-dialog'), findsNothing);
      expect(changes(), [
        {
          'kind': 'decide_offer',
          'number': 13,
          'offer': 1,
          'decision': 'drop',
          'delivered': false,
        },
      ]);
    });

    // P2-3: the status kept its share of the heading and the pill went past
    // the tab's edge in a narrow centre; the title gives way now.
    testWidgets('a narrow tab holds the offers pill and the status in its '
        'heading', (tester) async {
      tester.view.physicalSize = const Size(480, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpTab(
        tester,
        item: {
          ..._task13(),
          'status': 'waiting',
          'waits': [151, 163, 168, 170],
        },
        entries: longFeed(),
      );
      expect(tester.takeException(), isNull);
      final pill = tester.getRect(_key('tracker-task-offers-pill'));
      final status = tester.getRect(_key('tracker-task-status'));
      expect(status.right, lessThanOrEqualTo(480));
      expect(pill.right, lessThanOrEqualTo(480));
      expect(pill.overlaps(status), isFalse);
    });

    // P3-1: a number two folders hold takes no decision: no pill to press.
    testWidgets('a duplicate\'s heading has no offers pill', (tester) async {
      await pumpTab(
        tester,
        item: {..._task13(), 'duplicate': true},
        entries: longFeed(),
      );
      expect(_key('tracker-task-offers-pill'), findsNothing);
    });

    testWidgets('a tab its offers were asked of opens at the first open '
        'offer, and the ask is spent', (tester) async {
      final book = await pumpTab(tester, entries: longFeed());
      final tab = trackerTabPath(_project, TrackerNumber(13));
      // The tab is up: its pill pressed on a row asks it again.
      book.askOffers(tab);
      await tester.pumpAndSettle();

      expect(_key('tracker-offer-task-1'), findsOneWidget);
      expect(book.offersAsked(tab), isFalse);
    });

    testWidgets('an open offer offers its three decisions; a press sends '
        'decide_offer and opens the task made of it', (tester) async {
      final opened = <int>[];
      await pumpTab(tester, onOpenTask: opened.add);
      expect(_key('tracker-offer-task-1'), findsOneWidget);
      expect(_key('tracker-offer-fix-1'), findsOneWidget);
      expect(_key('tracker-offer-drop-1'), findsOneWidget);
      expect(find.text(en.trackerOfferMakeTask), findsOneWidget);

      helper.reply('tracker_change', {
        ..._list([
          _task13(
            offers: [
              {'number': 1, 'state': 'task'},
            ],
          ),
        ], rev: 2),
        'task': 21,
      });
      await tester.tap(_key('tracker-offer-task-1'));
      await settle(tester);
      expect(changes(), [
        // No console of its holder in the window: the helper leaves it
        // the note (task 181).
        {
          'kind': 'decide_offer',
          'number': 13,
          'offer': 1,
          'decision': 'task',
          'delivered': false,
        },
      ]);
      expect(opened, [21]);
    });

    // Task 185: the session's recommended decision wears the star the
    // recommended ways under a console wear, its reason on hover.
    testWidgets('the recommended decision wears a star and says why on '
        'hover; the others are as before', (tester) async {
      await pumpTab(tester, entries: [_note(_offerAdvised)]);
      expect(
        find.text('$recommendedSign ${en.trackerOfferMakeTask}'),
        findsOneWidget,
      );
      expect(find.text(en.trackerOfferFixHere), findsOneWidget);
      expect(find.text(en.trackerOfferDrop), findsOneWidget);
      final tip = find.byTooltip(
        en.trackerOfferRecommendedTip(
          'Its own requirements, not this task\'s.',
        ),
      );
      expect(tip, findsOneWidget);
      expect(
        find.descendant(of: tip, matching: _key('tracker-offer-task-1')),
        findsOneWidget,
      );
      for (final other in ['fix', 'drop']) {
        expect(
          find.ancestor(
            of: _key('tracker-offer-$other-1'),
            matching: find.byType(Tooltip),
          ),
          findsNothing,
          reason: other,
        );
      }
      // The star decides nothing: any press goes.
      await tester.tap(_key('tracker-offer-drop-1'));
      await settle(tester);
      expect(changes().single['decision'], 'drop');
    });

    // Review of task 185, round 1, finding 1: the row of decisions stood
    // on one line, past the feed's right edge in a narrow tab, its last
    // press out of reach; the star made it longer still.
    // Russian from 440 points: under it the heading's line of the folder
    // and «добавить теги» overflows, a defect of its own.
    for (final (locale, widths) in const [
      (Locale('en'), [380.0, 400.0, 440.0, 480.0]),
      (Locale('ru'), [440.0, 480.0]),
    ]) {
      for (final width in widths) {
        final at = '${locale.languageCode} $width';
        testWidgets('the decisions under an offer wrap in a narrow feed, '
            'each in sight and pressed, the feed\'s words under them clear: '
            '$at', (tester) async {
          addTearDown(tester.view.reset);
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 600);
          await pumpTab(
            tester,
            locale: locale,
            entries: [
              _note(_offerAdvisedDrop),
              {
                'at': '2026-12-06 10:20',
                'author': 'owner',
                'text': 'The words after the offer.',
              },
            ],
          );
          expect(tester.takeException(), isNull, reason: at);
          final feed = tester.state<TrackerFeedState>(find.byType(TrackerFeed));
          final presses = [
            for (final decision in TrackerOfferDecision.values)
              tester.getRect(_key('tracker-offer-${decision.name}-1')),
          ];
          for (final (i, decision) in TrackerOfferDecision.values.indexed) {
            expect(
              _key('tracker-offer-${decision.name}-1').hitTestable(),
              findsOneWidget,
              reason: '$at ${decision.name}',
            );
            expect(presses[i].right, lessThanOrEqualTo(width), reason: at);
          }
          final words = lookupAppLocalizations(locale);
          expect(
            find.text('$recommendedSign ${words.trackerOfferDrop}'),
            findsOneWidget,
            reason: at,
          );
          // The card keeps a blank line for each line of presses, and the
          // entry after it starts below the last of them.
          final lines = {for (final press in presses) press.top}.length;
          final page = feed.page!;
          final last = page.frames[page.entries.first.frame + 1].start;
          final card = page.text.substring(0, last).trimRight();
          expect(
            card,
            endsWith(List.filled(lines, trackerPictureFill).join('  \n')),
            reason: at,
          );
          final offer = feed.wordsOf(0)!;
          final after = feed.wordsOf(1)!;
          for (final press in presses) {
            expect(press.bottom, lessThanOrEqualTo(offer.bottom), reason: at);
            expect(press.bottom, lessThanOrEqualTo(after.top), reason: at);
          }
        });
      }
    }

    testWidgets('an offer with no recommendation has no star and no tip', (
      tester,
    ) async {
      await pumpTab(tester);
      expect(find.textContaining(recommendedSign), findsNothing);
      for (final decision in TrackerOfferDecision.values) {
        expect(
          find.ancestor(
            of: _key('tracker-offer-${decision.name}-1'),
            matching: find.byType(Tooltip),
          ),
          findsNothing,
          reason: decision.name,
        );
      }
    });

    testWidgets('the dialog of done puts each offer\'s star on its own '
        'button, a reason-less one with the bare tip', (tester) async {
      await pumpTab(
        tester,
        item: _task13(
          offers: [
            {'number': 1, 'state': 'open'},
            {'number': 2, 'state': 'open'},
          ],
        ),
        entries: [
          _note(_offerAdvised),
          _note(_offerIntoAdvised, at: '2026-12-06 10:20'),
        ],
      );
      await tester.tap(_key('tracker-task-status'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-task-status-done'));
      await settle(tester);
      final dialog = _key('tracker-offers-dialog');
      expect(dialog, findsOneWidget);
      String label(String key) => tester
          .widget<Text>(
            find.descendant(of: _key(key), matching: find.byType(Text)),
          )
          .textSpan!
          .toPlainText();
      expect(
        label('tracker-offer-dialog-13-1-task'),
        '$recommendedSign ${en.trackerOfferMakeTask}',
      );
      expect(label('tracker-offer-dialog-13-1-fix'), en.trackerOfferFixHere);
      expect(label('tracker-offer-dialog-13-1-drop'), en.trackerOfferDrop);
      expect(label('tracker-offer-dialog-13-2-task'), en.trackerOfferMakeTask);
      expect(
        label('tracker-offer-dialog-13-2-drop'),
        '$recommendedSign ${en.trackerOfferDrop}',
      );
      expect(
        find.descendant(
          of: find.byTooltip(
            en.trackerOfferRecommendedTip(
              'Its own requirements, not this task\'s.',
            ),
          ),
          matching: _key('tracker-offer-dialog-13-1-task'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byTooltip(en.trackerOfferRecommendedTipBare),
          matching: _key('tracker-offer-dialog-13-2-drop'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a task made in another project opens where the window '
        'shows that project\'s items, and the list keeps its own project', (
      tester,
    ) async {
      final opened = <int>[];
      final elsewhere = <(String, int)>[];
      _links.trackerItem = (project, item) =>
          elsewhere.add((project, item.number!));
      addTearDown(() => _links.trackerItem = null);
      final book = await pumpTab(tester, onOpenTask: opened.add);
      // The answer is the list too: the other project has a key of its
      // own, `task_project`, and the list's `project` stays this one's.
      helper.reply('tracker_change', {
        ..._list([_task13()], rev: 2),
        'task': 4,
        'task_project': '/Users/owner/dev/flutter_pty',
      });
      await tester.tap(_key('tracker-offer-task-1'));
      await settle(tester);
      expect(changes().single['decision'], 'task');
      expect(opened, isEmpty);
      expect(elsewhere, [('/Users/owner/dev/flutter_pty', 4)]);
      expect(book.list(_project)?.project, _project);
    });

    // The review of task 167, round 2, P2-6: the dialog of a close made the
    // task and opened nothing, where a press in the feed opens it.
    testWidgets('a task for later chosen in the dialog of done opens its tab '
        'once the dialog is gone', (tester) async {
      final opened = <int>[];
      await pumpTab(tester, onOpenTask: opened.add);
      helper.reply('tracker_change', {
        ..._list([_task13()], rev: 2),
        'task': 21,
      });
      await tester.tap(_key('tracker-task-status'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-task-status-done'));
      await settle(tester);
      await tester.tap(_key('tracker-offer-dialog-13-1-task'));
      await settle(tester);

      expect(_key('tracker-offers-dialog'), findsNothing);
      // No console of its holder in the window: the helper leaves it the
      // note (task 181).
      expect(changes().first, {
        'kind': 'decide_offer',
        'number': 13,
        'offer': 1,
        'decision': 'task',
        'delivered': false,
      });
      expect(opened, [21]);
    });

    testWidgets('a decided offer offers no buttons', (tester) async {
      await pumpTab(
        tester,
        item: _task13(
          offers: [
            {'number': 1, 'state': 'fix'},
          ],
        ),
        entries: [
          _note(_offer),
          _note(
            'offer 1 decided by the owner: fix it here',
            at: '2026-12-06 10:30',
          ),
        ],
      );
      expect(_key('tracker-offer-actions-1'), findsNothing);
      expect(_key('tracker-offer-task-1'), findsNothing);
    });

    // Task 256: the owner's words that meant to accept the gate the task
    // waits at, and that the tracker did not count, offer «Accept» under
    // them, where an open offer's decisions stand; the press is «Accept».
    group('accept under the owner\'s words', () {
      final words = [
        _note('ready for review by claude app'),
        {'at': '2026-12-06 10:20', 'author': 'owner', 'text': 'Fine, accept'},
      ];
      final noOffers = _task13(offers: const []);

      testWidgets('the press under them sends what «Accept» sends', (
        tester,
      ) async {
        await pumpTab(
          tester,
          item: noOffers,
          entries: words,
          nearAccepts: [
            {'entry': 1, 'stage': 'acceptance', 'item': 13},
          ],
        );
        final press = _key('tracker-accept-near-13-1');
        expect(
          find.descendant(
            of: press,
            matching: find.text('Accept “Acceptance”'),
          ),
          findsOneWidget,
        );
        expect(en.trackerAcceptNear('Acceptance'), 'Accept “Acceptance”');
        expect(ru.trackerAcceptNear('Приёмка'), 'Принять «Приёмка»');
        helper.reply('tracker_change', _list([noOffers], rev: 2));
        await tester.tap(press);
        await settle(tester);
        expect(changes(), [
          {
            'kind': 'accept_stage',
            'number': 13,
            'stage': 'acceptance',
            'since': 4,
          },
        ]);
      });

      testWidgets('no mark, or a mark of a stage the task left, offers '
          'nothing', (tester) async {
        await pumpTab(tester, item: noOffers, entries: words);
        expect(_key('tracker-accept-near-13-1'), findsNothing);
        await pumpTab(
          tester,
          item: noOffers,
          entries: words,
          nearAccepts: [
            {'entry': 1, 'stage': 'build', 'item': 13},
          ],
        );
        expect(_key('tracker-accept-near-13-1'), findsNothing);
      });

      // The review of task 256, finding 1: the owner's words typed into
      // the lead's console go to the epic's feed; «Accept» under them
      // there names the task, and the press accepts the task's gate.
      testWidgets('under words in the epic\'s feed, the press names the '
          'task and accepts its gate', (tester) async {
        final epic = _itemJson(
          12,
          isEpic: true,
          folder: '12-epic',
          more: {'stage': 'plan'},
        );
        final task = {..._task13(offers: const []), 'epic': 12};
        await pumpTab(
          tester,
          item: epic,
          others: [task],
          entries: [
            _note('ready for review by claude app'),
            {
              'at': '2026-12-06 10:20',
              'author': 'owner',
              'text': '#13 fine, accept',
            },
          ],
          nearAccepts: [
            {'entry': 1, 'stage': 'acceptance', 'item': 13},
          ],
        );
        final press = _key('tracker-accept-near-13-1');
        expect(
          find.descendant(
            of: press,
            matching: find.text('Accept “Acceptance” #13'),
          ),
          findsOneWidget,
        );
        expect(
          en.trackerAcceptNearOf('Acceptance', 13),
          'Accept “Acceptance” #13',
        );
        expect(ru.trackerAcceptNearOf('Приёмка', 13), 'Принять «Приёмка» #13');
        helper.reply('tracker_change', _list([epic, task], rev: 2));
        await tester.tap(press);
        await settle(tester);
        expect(changes(), [
          {
            'kind': 'accept_stage',
            'number': 13,
            'stage': 'acceptance',
            'since': 4,
          },
        ]);
      });

      test('the task reads the mark; a broken one is none', () {
        TrackerTask read(Object? mark) => TrackerTask.fromJson({
          'item': noOffers,
          'folder': '/tmp/13-task',
          'body': 'The request.',
          'entries': words,
          'files': <Object?>[],
          'near_accepts': mark,
        });
        expect(
          read([
            {'entry': 1, 'stage': 'acceptance', 'item': 13},
            {'entry': -1, 'stage': 'acceptance', 'item': 13},
            {'entry': 1, 'stage': 'acceptance'},
            {'entry': 1, 'item': 13},
            {'entry': 2, 'stage': 'plan', 'item': 12},
          ]).nearAccepts,
          [
            (entry: 1, stage: 'acceptance', item: 13),
            (entry: 2, stage: 'plan', item: 12),
          ],
        );
        expect(read(null).nearAccepts, isEmpty);
        expect(
          read({'entry': 1, 'stage': 'acceptance', 'item': 13}).nearAccepts,
          isEmpty,
        );
      });
    });

    testWidgets('accept on the last stage asks for the open offers first, '
        'then accepts', (tester) async {
      await pumpTab(tester);
      await tester.tap(_key('tracker-tab-stage-accept'));
      await settle(tester);
      expect(_key('tracker-offers-dialog'), findsOneWidget);
      expect(find.text(en.trackerOffersFirstTitle), findsOneWidget);
      expect(
        find.text('Finding 1 · The parser drops tabs'),
        findsOneWidget,
        reason: 'its title, read from the feed',
      );
      expect(changes(), isEmpty, reason: 'nothing goes before the decisions');

      await tester.tap(_key('tracker-offer-dialog-13-1-drop'));
      await settle(tester);
      expect(_key('tracker-offers-dialog'), findsNothing);
      expect(changes(), [
        // No console of its holder in the window: the helper leaves it
        // the note (task 181).
        {
          'kind': 'decide_offer',
          'number': 13,
          'offer': 1,
          'decision': 'drop',
          'delivered': false,
        },
        {
          'kind': 'accept_stage',
          'number': 13,
          'stage': 'acceptance',
          'since': 4,
        },
      ]);
    });

    testWidgets('done in the menu asks first, with fix it here; dropped '
        'offers no fix; leaving sends nothing', (tester) async {
      await pumpTab(tester);
      await tester.tap(_key('tracker-task-status'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-task-status-done'));
      await settle(tester);
      expect(_key('tracker-offers-dialog'), findsOneWidget);
      expect(_key('tracker-offer-dialog-13-1-fix'), findsOneWidget);
      await tester.tap(find.text(en.stopCancel));
      await settle(tester);
      expect(_key('tracker-offers-dialog'), findsNothing);
      expect(changes(), isEmpty);

      await tester.tap(_key('tracker-task-status'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-task-status-dropped'));
      await settle(tester);
      expect(_key('tracker-offers-dialog'), findsOneWidget);
      expect(_key('tracker-offer-dialog-13-1-fix'), findsNothing);
      expect(_key('tracker-offer-dialog-13-1-task'), findsOneWidget);
      await tester.tap(_key('tracker-offer-dialog-13-1-task'));
      await settle(tester);
      expect(changes(), [
        // No console of its holder in the window: the helper leaves it
        // the notes (task 181).
        {
          'kind': 'decide_offer',
          'number': 13,
          'offer': 1,
          'decision': 'task',
          'delivered': false,
        },
        {
          'kind': 'set_status',
          'number': 13,
          'status': 'dropped',
          'delivered': false,
        },
      ]);
    });

    // P2-2 of codex's review: a fix decided in the dialog is a fix in this
    // task; a close at once would lose it.
    testWidgets('fix it here in the dialog of done is typed into the '
        'holder\'s console', (tester) async {
      final console = FakeSessionInput();
      final book = await pumpTab(
        tester,
        item: {..._task13(), 'session': 'claude a1'},
      );
      book.sessions = fakeSessions(inputs: {'claude a1': console});
      await tester.tap(_key('tracker-task-status'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-task-status-done'));
      await settle(tester);
      await tester.tap(_key('tracker-offer-dialog-13-1-fix'));
      await settle(tester);

      expect(changes().single.containsKey('delivered'), isFalse);
      expect(console.sent, [
        '$trackerToldMark${en.trackerToldOfferFix('task', 1, 13, 'Task 13')}',
      ]);
    });

    testWidgets('fix it here in the dialog of done keeps the task: no '
        'set_status goes, and the tab says why, read again or not', (
      tester,
    ) async {
      await pumpTab(tester);
      await tester.tap(_key('tracker-task-status'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-task-status-done'));
      await settle(tester);
      int reads() => [
        for (final request in helper.requests)
          if (request.type == 'tracker_task') request,
      ].length;
      final before = reads();
      await tester.tap(_key('tracker-offer-dialog-13-1-fix'));
      await settle(tester);
      expect(_key('tracker-offers-dialog'), findsNothing);
      expect(changes(), [
        {
          'kind': 'decide_offer',
          'number': 13,
          'offer': 1,
          'decision': 'fix',
          'delivered': false,
        },
      ]);
      expect(
        reads(),
        greaterThan(before),
        reason: 'the decision makes the tab read the task again',
      );
      expect(
        tester.widget<Text>(_key('tracker-task-problem')).data,
        en.trackerOffersFixStays,
      );
      expect(
        ru.trackerOffersFixStays,
        'Не закрыто: находку исправят в её задаче, и задача остаётся.',
      );
    });

    testWidgets('a fix in the dialog keeps the task though the owner leaves '
        'the other offers undecided', (tester) async {
      await pumpTab(
        tester,
        item: _task13(
          offers: [
            {'number': 1, 'state': 'open'},
            {'number': 2, 'state': 'open'},
          ],
        ),
        entries: [
          _note(_offer),
          _note(_offerInto, at: '2026-12-06 10:20'),
        ],
      );
      await tester.tap(_key('tracker-tab-stage-accept'));
      await settle(tester);
      await tester.tap(_key('tracker-offer-dialog-13-1-fix'));
      await settle(tester);
      expect(_key('tracker-offers-dialog'), findsOneWidget);
      await tester.tap(find.text(en.stopCancel));
      await settle(tester);
      expect(_key('tracker-offers-dialog'), findsNothing);
      expect(changes(), [
        {
          'kind': 'decide_offer',
          'number': 13,
          'offer': 1,
          'decision': 'fix',
          'delivered': false,
        },
      ]);
      expect(
        tester.widget<Text>(_key('tracker-task-problem')).data,
        en.trackerOffersFixStays,
      );
    });

    testWidgets('a refused decision stays in the dialog, said, and nothing '
        'closes', (tester) async {
      await pumpTab(tester);
      helper.refuse(
        'tracker_change',
        code: 'tracker_offer_decided',
        message: 'Offer 1 of task 13 is decided already.',
      );
      await tester.tap(_key('tracker-tab-stage-accept'));
      await settle(tester);
      await tester.tap(_key('tracker-offer-dialog-13-1-fix'));
      await settle(tester);
      expect(_key('tracker-offers-dialog'), findsOneWidget);
      expect(
        find.text(en.trackerRefused('tracker_offer_decided')),
        findsOneWidget,
      );
      expect(_key('tracker-offer-dialog-13-1-fix'), findsOneWidget);
    });
  });
}
