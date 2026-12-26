import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_edits.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_page.dart';
import 'package:saqlume/tracker/tracker_stage_actions.dart';

/// A periodic task's row as the helper's list carries it.
TrackerItem _routine({
  List<Map<String, Object?>> offers = const [],
  Map<String, Object?>? editOpen,
}) => TrackerItem.fromJson({
  'number': 40,
  'folder': '40',
  'is_epic': false,
  'is_release': false,
  'is_routine': true,
  'title': 'News of the CLIs',
  'status': null,
  'order': 1024,
  'created': '2026-12-14 10:00',
  'closed': null,
  'entries': 0,
  'images': 0,
  'header_broken': false,
  'duplicate': false,
  'offers': offers,
  'routine': {
    'status': 'open',
    'runner': 'agent',
    'rule': 'daily 09:00',
    'edit_open': ?editOpen,
  },
});

TrackerTask _task(TrackerItem item, List<String> notes) => TrackerTask(
  item: item,
  folder: '/tracker/40',
  body: '',
  entries: [
    for (final note in notes)
      TrackerEntry(at: '2026-12-14 10:00', author: 'note', text: note),
  ],
  files: const [],
);

void main() {
  test('An edit note reads back as the helper writes it', () {
    final edit = trackerRoutineEditOf(
      'edit 2 by saqlume#319: the review asks for a second source\n'
      'session: claude 8f2e\n'
      'recommend: accept: the source is official\n'
      'verdict: a real gap: the run misses the changelog\n'
      'base: 0123456789abcdef\n'
      'title: "News" → "News of the CLIs"\n'
      'set rule: "daily 09:00" → "weekdays 10:00"\n'
      'set command: null → "echo \\"a → b\\""\n'
      'script: edit-2.sh\n'
      'text:\n'
      '  Read the changelog.\n'
      '- Post a summary.\n'
      '+ Post a summary with links.\n'
      '\n'
      '+\n',
    )!;
    expect(edit.number, 2);
    expect(edit.by, 'saqlume#319');
    expect(edit.reason, 'the review asks for a second source');
    expect(edit.session, 'claude 8f2e');
    expect(edit.recommend, TrackerEditDecision.accept);
    expect(edit.recommendReason, 'the source is official');
    expect(edit.verdict, 'a real gap: the run misses the changelog');
    expect(edit.base, '0123456789abcdef');
    expect(edit.title, (was: 'News', now: 'News of the CLIs'));
    // An arrow inside a JSON string is the command's own.
    expect(edit.settings, {
      'rule': (was: 'daily 09:00', now: 'weekdays 10:00'),
      'command': (was: null, now: 'echo "a → b"'),
    });
    expect(edit.script, 'edit-2.sh');
    expect(edit.touchesCommand, isTrue);
    expect(edit.text, [
      (fate: TrackerRequestLineFate.kept, text: 'Read the changelog.'),
      (fate: TrackerRequestLineFate.gone, text: 'Post a summary.'),
      (fate: TrackerRequestLineFate.came, text: 'Post a summary with links.'),
      (fate: TrackerRequestLineFate.kept, text: ''),
      (fate: TrackerRequestLineFate.came, text: ''),
    ]);
  });

  test('An edit of the schedule alone does not touch the command', () {
    final edit = trackerRoutineEditOf(
      'edit 1 by s: later\nbase: ab\nset limit: "600" → "900"\n',
    )!;
    expect(edit.touchesCommand, isFalse);
    expect(edit.recommend, isNull);
    expect(edit.text, isNull);
  });

  // The helper refuses an edit of the place without the Allow (task 522).
  test('An edit of where the command goes alone touches the command', () {
    for (final change in ['null → "terminal"', '"bottom" → null']) {
      final edit = trackerRoutineEditOf(
        'edit 1 by s: it asks for input\nbase: ab\nset place: $change\n',
      )!;
      expect(edit.touchesCommand, isTrue, reason: change);
    }
  });

  // A key the window does not know leaves the whole edit with no card: the
  // owner is asked and has nothing to press (review of the pause of task
  // 152).
  test('An edit of every setting the helper lets change reads back', () {
    final source = File('native/Sources/SaqlumeCore/Domain/RoutineEdits.swift')
        .readAsStringSync();
    final keys = [
      for (final key in RegExp('"([a-z_]+)"').allMatches(
        RegExp(r'static let keys = \[([^\]]+)\]').firstMatch(source)![1]!,
      ))
        key[1]!,
    ];
    expect(keys, contains('on_return'));
    expect(trackerEditKeys, keys);
    final edit = trackerRoutineEditOf(
      'edit 1 by s: why\nbase: ab\n'
      '${[for (final key in keys) 'set $key: null → "x"\n'].join()}',
    );
    expect(edit?.settings.keys, keys);
    for (final locale in const [Locale('en'), Locale('ru')]) {
      final words = lookupAppLocalizations(locale);
      final names = {for (final key in keys) words.trackerEditSettingName(key)};
      expect(names, hasLength(keys.length), reason: '$locale: $names');
      expect(names, isNot(contains('?')), reason: '$locale');
      expect(
        trackerEditValue(words, 'when', 'away'),
        words.trackerRoutineOnlyAway,
      );
      expect(
        trackerEditValue(words, 'on_return', 'pause'),
        words.awayReturnName('pause'),
      );
      expect(
        trackerEditValue(words, 'on_return', null),
        words.trackerEditNoValue,
      );
    }
  });

  test('A note not of an edit is none', () {
    for (final text in [
      'offer 1 by s: a finding',
      'edit 1 by s: no base',
      'edit 1 by s: why\nbase: ab\nset colour: "a" → "b"',
      'edit 1 by s: why\nbase: ab\ntitle: "a" "b"',
      'edit 1 by s: why\nbase: ab\ntext:\nnot a diff line',
      'edit 1 by s: why\nbase: ab\nsomething else',
    ]) {
      expect(trackerRoutineEditOf(text), isNull, reason: text);
    }
  });

  test('The ends of an edit read back as the helper writes them', () {
    expect(trackerEditEndOf('edit 3 decided by the owner: accepted'), (
      edit: 3,
      state: TrackerOfferState.accepted,
      by: null,
      quote: null,
    ));
    expect(
      trackerEditEndOf(
        "edit 3 decided by saqlume#319 on the owner's word: rejected\n"
        'не надо',
      ),
      (
        edit: 3,
        state: TrackerOfferState.rejected,
        by: 'saqlume#319',
        quote: 'не надо',
      ),
    );
    expect(
      trackerEditEndOf('edit 3 replaced by edit 4')?.state,
      TrackerOfferState.replaced,
    );
    expect(
      trackerEditEndOf('edit 3 lapsed: closed')?.state,
      TrackerOfferState.lapsed,
    );
    expect(trackerEditEndOf('edit 3 decided by the owner: maybe'), isNull);
  });

  test("The header's state of an edit wins over the feed's ends", () {
    final task = _task(
      _routine(
        offers: [
          {'number': 1, 'state': 'replaced'},
          {'number': 2, 'state': 'edit'},
        ],
      ),
      ['edit 1 by s: a\nbase: ab', 'edit 2 by s: b\nbase: ab'],
    );
    final ends = trackerEditEndsOf(task);
    expect(trackerEditStateOf(task.item, 1, ends), TrackerOfferState.replaced);
    expect(trackerEditStateOf(task.item, 2, ends), TrackerOfferState.edit);
  });

  test("An archived task's edit stands as its end notes say (finding 10)", () {
    // The archive's snapshot has no header in the window: no offers.
    final task = _task(_routine(), [
      'edit 1 by s: a\nbase: ab',
      'edit 2 by s: b\nbase: ab',
      'edit 1 replaced by edit 2',
      'edit 2 decided by the owner: accepted',
      'edit 3 by s: c\nbase: cd',
      'edit 3 lapsed: closed',
    ]);
    final ends = trackerEditEndsOf(task);
    expect(trackerEditStateOf(task.item, 1, ends), TrackerOfferState.replaced);
    expect(trackerEditStateOf(task.item, 2, ends), TrackerOfferState.accepted);
    expect(trackerEditStateOf(task.item, 3, ends), TrackerOfferState.lapsed);
  });

  test('An edit that waits is one decision of the owner', () {
    final item = _routine(
      offers: [
        {'number': 1, 'state': 'rejected'},
        {'number': 2, 'state': 'edit'},
      ],
      editOpen: {'number': 2, 'session': 'claude 8f2e', 'title': 'why'},
    );
    expect(item.waitingOffers, [2]);
    expect(item.openOffers, isEmpty, reason: 'no finding waits');
    expect(trackerToDecide(item, null), 1);
    expect(item.editOpen, (number: 2, session: 'claude 8f2e', reason: 'why'));
    expect(
      TrackerTask(
        item: item,
        folder: '',
        body: '',
        entries: const [],
        files: const [],
      ).routineSummary('/p')?.editsOpen,
      1,
    );
  });

  test('The edits of the answer of a task read their facts', () {
    final task = TrackerTask.fromJson({
      'item': {
        'number': 40,
        'folder': '40',
        'title': 'T',
        'order': 1,
        'is_routine': true,
        'routine': {'status': 'open', 'runner': 'command'},
      },
      'base': 'aa11',
      'edits': [
        {
          'number': 1,
          'state': 'edit',
          'stale': true,
          'script': 'echo hi\n',
          'script_print': 'ff00',
        },
        {'state': 'edit'},
      ],
    });
    expect(task.base, 'aa11');
    expect(task.edits, hasLength(1));
    final facts = task.editFacts(1)!;
    expect(facts.stale, isTrue);
    expect(facts.script, 'echo hi\n');
    expect(facts.scriptPrint, 'ff00');
    expect(task.editFacts(2), isNull);
  });

  test("The owner's decision on an edit goes to the helper whole", () {
    expect(
      const TrackerDecideEdit(
        ref: TrackerNumber(40),
        edit: 2,
        decision: TrackerEditDecision.accept,
        base: 'aa11',
        scriptPrint: 'ff00',
      ).toJson(),
      {
        'kind': 'decide_edit',
        'number': 40,
        'edit': 2,
        'decision': 'accept',
        'base': 'aa11',
        'script_print': 'ff00',
      },
    );
    expect(
      const TrackerDecideEdit(
        ref: TrackerNumber(40),
        edit: 2,
        decision: TrackerEditDecision.reject,
        base: 'aa11',
      ).toJson().containsKey('script_print'),
      isFalse,
    );
  });

  test('A rule and a limit read as the bar of the task says them (the trial of '
      'task 334)', () {
    final words = lookupAppLocalizations(const Locale('ru'));
    expect(
      trackerEditValue(words, 'rule', 'at 10:00 mon,thu'),
      'пн, чт в 10:00',
    );
    expect(
      trackerEditValue(words, 'rule', 'at 10:00 monthly 15'),
      'каждое 15-е в 10:00',
    );
    expect(trackerEditValue(words, 'limit', '3600'), '1 ч');
    expect(trackerEditValue(words, 'limit', '5400'), '1 ч 30 мин');
    expect(trackerEditValue(words, 'limit', 'soon'), 'soon');
    expect(trackerEditValue(words, 'rule', null), words.trackerEditNoValue);
  });
}
