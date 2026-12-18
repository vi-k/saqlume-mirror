import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/formatting.dart' show formatClockTime;
import 'package:saqlume/core/model/agent_session.dart' show AgentVendor;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_review_bar.dart';

// The review the app runs of a task, as the window reads it from a task's
// header and says it in a row (task 390).

final _en = lookupAppLocalizations(const Locale('en'));

Map<String, Object?> _run(Map<String, Object?> more) => {
  'id': 'r1',
  'phase': 'reviewer',
  'step': 'reviewer',
  'stage': 'review',
  'brief': 2,
  'since': '2026-12-17T15:40:00+05:00',
  ...more,
};

void main() {
  setUpAll(initializeDateFormatting);

  group('a review read from the wire', () {
    test('it reads every field the helper writes', () {
      final run = TrackerReviewRun.tryFromJson(
        _run({
          'phase': 'waiting',
          'step': 'judge',
          'agent': {'vendor': 'claude', 'model': 'opus', 'effort': 'high'},
          'reviewer': {'vendor': 'codex', 'model': 'gpt-6.3-astra'},
          'found': 5,
          'until': '2026-12-17T18:40:00+05:00',
          'out': [
            {
              'agent': {'vendor': 'claude', 'model': 'opus'},
              'why': 'limit',
              'until': '2026-12-17T18:40:00+05:00',
            },
          ],
        }),
      )!;
      expect(run.id, 'r1');
      expect(run.phase, TrackerReviewPhase.waiting);
      expect(run.judging, isTrue);
      expect(run.stage, 'review');
      expect(run.since, DateTime.parse('2026-12-17T15:40:00+05:00'));
      expect(run.agent?.vendor, AgentVendor.claude);
      expect(run.agent?.model, 'opus');
      expect(run.agent?.effort, 'high');
      expect(run.reviewer?.vendor, AgentVendor.codex);
      expect(run.reviewer?.effort, isNull);
      expect(run.found, 5);
      expect(run.until, DateTime.parse('2026-12-17T18:40:00+05:00'));
      expect(run.out.single.agent.vendor, AgentVendor.claude);
      expect(run.out.single.why, TrackerReviewOutWhy.limit);
      expect(run.out.single.until, run.until);
      expect(run.goes, isFalse);
      expect(run.stuck, isFalse);
    });

    test('a phase this build does not know reads as none, and so does a '
        'review without its stage or start', () {
      expect(TrackerReviewRun.tryFromJson(_run({'phase': 'thinking'})), isNull);
      expect(TrackerReviewRun.tryFromJson(_run({'stage': null})), isNull);
      expect(TrackerReviewRun.tryFromJson(_run({'since': 'soon'})), isNull);
      expect(TrackerReviewRun.tryFromJson('reviewer'), isNull);
    });

    test('an agent out for a reason or of a vendor this build does not know '
        'is left out, and a negative count is none', () {
      final run = TrackerReviewRun.tryFromJson(
        _run({
          'phase': 'waiting',
          'found': -1,
          'out': [
            {
              'agent': {'vendor': 'codex'},
              'why': 'tired',
            },
            {
              'agent': {'vendor': 'gemini'},
              'why': 'limit',
            },
            {
              'agent': {'vendor': 'codex'},
              'why': 'login',
            },
          ],
        }),
      )!;
      expect(run.found, isNull);
      expect([for (final out in run.out) out.why], [TrackerReviewOutWhy.login]);
      expect(run.stuck, isTrue);
    });

    test("a task's header carries it, and a task without one has none", () {
      Map<String, Object?> item(Object? run) => {
        'number': 7,
        'folder': '7-task',
        'title': 'Task 7',
        'status': 'working',
        'review_run': ?run,
      };
      expect(
        TrackerItem.fromJson(item(_run({}))).reviewRun?.phase,
        TrackerReviewPhase.reviewer,
      );
      expect(TrackerItem.fromJson(item(null)).reviewRun, isNull);
      expect(
        TrackerItem.fromJson(item(_run({'phase': 'thinking'}))).reviewRun,
        isNull,
      );
    });
  });

  group("a row's line", () {
    String? line(Map<String, Object?> more) => trackerReviewRowLine(
      _en,
      TrackerReviewRun.tryFromJson(_run(more)),
    )?.text;

    test('it names the vendor that goes, and says it goes without one', () {
      expect(
        line({
          'agent': {'vendor': 'claude'},
        }),
        'review goes on · claude',
      );
      expect(line({}), 'review goes on');
    });

    test('a wait says till when, and only nobody left calls the owner', () {
      final until = DateTime.parse('2026-12-17T18:40:00+05:00');
      expect(
        line({'phase': 'waiting', 'until': '2026-12-17T18:40:00+05:00'}),
        'review waits for a limit till ${formatClockTime(_en, until)}',
      );
      final nobody = trackerReviewRowLine(
        _en,
        TrackerReviewRun.tryFromJson(_run({'phase': 'waiting'})),
      )!;
      expect(nobody.text, 'nobody is left to run the review');
      expect(nobody.calling, isTrue);
      expect(line({'phase': 'stopped'}), 'review stopped');
      expect(line({'phase': 'judged'}), isNull);
      expect(trackerReviewRowLine(_en, null), isNull);
    });

    test('the banner names each vendor and reason once', () {
      final run = TrackerReviewRun.tryFromJson(
        _run({
          'phase': 'waiting',
          'out': [
            {
              'agent': {'vendor': 'claude', 'model': 'opus'},
              'why': 'crashed',
            },
            {
              'agent': {'vendor': 'claude', 'model': 'sonnet'},
              'why': 'crashed',
            },
            {
              'agent': {'vendor': 'codex'},
              'why': 'not_installed',
            },
          ],
        }),
      )!;
      expect(
        trackerReviewOutsWords(_en, run),
        'claude: crashed, codex: not installed',
      );
    });
  });
}
