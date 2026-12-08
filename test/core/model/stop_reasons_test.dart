import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/release_status.dart';
import 'package:saqlume/core/model/stop.dart';

void main() {
  /// Two vocabularies, not one. The panel used to translate both through the
  /// table written for refusals, and seven of the eight result reasons came out
  /// as the general sentence — in the report of a stop that did not happen.
  test(
    'every refusal reason is in its fixture and the fixture invents none',
    () {
      expect(
        _words('stop-refusal-reasons.json').toSet(),
        StopRefusalReason.values
            .where((reason) => reason != StopRefusalReason.unknown)
            .map((reason) => reason.name)
            .toSet(),
      );
    },
  );

  test(
    'every result reason is in its fixture and the fixture invents none',
    () {
      expect(
        _words('stop-result-reasons.json').toSet(),
        StopResultReason.values
            .where((reason) => reason != StopResultReason.unknown)
            .map((reason) => reason.name)
            .toSet(),
      );
    },
  );

  /// The third of the three, and the last one that had nothing holding both
  /// sides to it. Nothing had drifted yet — this is what keeps it that way.
  test(
    'every exclusion reason is in its fixture and the fixture invents none',
    () {
      expect(
        _words('stop-exclusion-reasons.json').toSet(),
        StopExclusionReason.values
            .where((reason) => reason != StopExclusionReason.unknown)
            .map((reason) => reason.name)
            .toSet(),
      );
    },
  );

  /// Alone among the three, this one keeps the raw word: the list is a report
  /// about processes deliberately left alive, and a reason nobody can account
  /// for is exactly the one worth reading literally.
  test('an exclusion this build cannot name keeps the word it arrived as', () {
    final exclusion = StopExclusion.fromJson({
      'identity': const {'pid': 7, 'start_time': 1, 'uid': 501},
      'reason': 'somethingLaterBuildsKnow',
    });

    expect(exclusion.reason, StopExclusionReason.unknown);
    expect(exclusion.reasonName, 'somethingLaterBuildsKnow');
  });

  test('the two vocabularies share only the word they both mean', () {
    expect(
      _words('stop-refusal-reasons.json')
          .toSet()
          .intersection(_words('stop-result-reasons.json').toSet()),
      {'snapshotUnavailable'},
    );
  });

  test('a reason from a later helper reads as unknown', () {
    expect(StopRefusalReason.fromWire('invented'), StopRefusalReason.unknown);
    expect(StopResultReason.fromWire(null), StopResultReason.unknown);
  });

  group('a challenge', () {
    test('that is ready carries what a ready challenge has', () {
      final challenge = StopChallenge.fromJson(_readyChallenge());

      expect(challenge, isA<StopChallengeReady>());
      final ready = challenge as StopChallengeReady;
      expect(ready.id, 'challenge-1');
      expect(ready.summary.processCount, 3);
      expect(ready.expiresAt, DateTime.utc(2026, 8, 24, 9, 1));
      expect(ready.operation, StopOperation.graceful);
      // A session's stop names no pids: its tree is the target.
      expect(ready.summary.pids, isNull);
    });

    test('of processes names the pids the helper will signal', () {
      final ready = StopChallenge.fromJson({
        ..._readyChallenge(),
        'summary': {
          'process_count': 2,
          'resident_bytes': 1,
          'pids': [101, 103],
        },
      }) as StopChallengeReady;
      expect(ready.summary.pids, [101, 103]);
      expect(
        () => StopChallenge.fromJson({
          ..._readyChallenge(),
          'summary': {
            'process_count': 1,
            'resident_bytes': 1,
            'pids': ['101'],
          },
        }),
        throwsFormatException,
      );
    });

    test('that was refused carries its reason and no identifier at all', () {
      final challenge = StopChallenge.fromJson({
        'id': null,
        'state': 'rejected',
        'reason': 'unsafeTarget',
        'operation': 'graceful',
        'summary': null,
        'expires_at': null,
      });

      expect(
        challenge,
        isA<StopChallengeRejected>().having(
          (rejected) => rejected.reason,
          'reason',
          StopRefusalReason.unsafeTarget,
        ),
      );
    });

    /// Not a word from a later build but a broken answer: there is nothing to
    /// confirm with, and a shape that allowed it made every caller write `id!`
    /// beside a getter that had already checked.
    test('that says it is ready without an identifier is refused', () {
      expect(
        () => StopChallenge.fromJson(_readyChallenge()..remove('id')),
        throwsFormatException,
      );
      expect(
        () => StopChallenge.fromJson(_readyChallenge()..remove('summary')),
        throwsFormatException,
      );
      expect(
        () => StopChallenge.fromJson(_readyChallenge()..remove('expires_at')),
        throwsFormatException,
      );
    });
  });

  group('a result', () {
    test('that ran carries the identifier a force stop escalates from', () {
      final result = StopResult.fromJson(_result(state: 'partial'));

      final carriedOut = result as StopCarriedOut;
      expect(carriedOut.id, 'result-1');
      expect(carriedOut.outcome, StopOutcome.partial);
      expect(carriedOut.canEscalate, isTrue);
    });

    test('with nothing left running has nothing to escalate', () {
      final result = StopResult.fromJson(
        _result(state: 'completed', remaining: const []),
      ) as StopCarriedOut;

      expect(result.outcome, StopOutcome.completed);
      expect(result.canEscalate, isFalse);
    });

    /// A refusal signalled nothing, so there is nothing to force — whatever is
    /// still running. That used to rest on `id != null`, which a refusal
    /// sometimes has.
    test('that was refused is not a thing to escalate from', () {
      final result = StopResult.fromJson(
        _result(state: 'rejected', reason: 'expired'),
      );

      expect(result, isA<StopRefused>());
      expect((result as StopRefused).reason, StopResultReason.expired);
      expect(result.remaining, isNotEmpty);
    });
  });

  group('an update check', () {
    test('names the version it found', () {
      final status = ReleaseStatus.fromJson({
        'state': 'newer',
        'current_version': '1.0.0',
        'latest_version': '1.1.0',
        'release_url': 'https://github.com/vi-k/saqlume/releases/1.1.0',
      });

      expect(
        status,
        isA<ReleaseNewer>()
            .having((newer) => newer.latestVersion, 'latest', '1.1.0')
            .having((newer) => newer.currentVersion, 'current', '1.0.0'),
      );
    });

    test('with nothing to check says only that', () {
      expect(
        ReleaseStatus.fromJson(const {'state': 'disabled'}),
        isA<ReleaseChecksOff>(),
      );
      expect(
        ReleaseStatus.fromJson(const {'state': 'unavailable'}),
        isA<ReleaseFeedMissing>(),
      );
    });

    /// «saqlume  is the latest release» — with the version missing — is what the
    /// old shape printed, because every field was optional in every state.
    test('that claims a version without naming it is refused', () {
      expect(
        () => ReleaseStatus.fromJson(const {'state': 'current'}),
        throwsFormatException,
      );
      expect(
        () => ReleaseStatus.fromJson(const {
          'state': 'newer',
          'latest_version': '1.1.0',
        }),
        throwsFormatException,
      );
    });
  });
}

Map<String, Object?> _readyChallenge() => {
  'id': 'challenge-1',
  'state': 'ready',
  'reason': null,
  'operation': 'graceful',
  'summary': {'process_count': 3, 'resident_bytes': 1073741824},
  'expires_at': '2026-08-24T09:01:00.000Z',
};

Map<String, Object?> _result({
  required String state,
  String? reason,
  List<Map<String, Object?>> remaining = const [
    {'pid': 101, 'start_time': 2, 'uid': 501},
  ],
}) => {
  'id': 'result-1',
  'operation': 'graceful',
  'state': state,
  'reason': reason,
  'exited': const [
    {'pid': 100, 'start_time': 1, 'uid': 501},
  ],
  'remaining': remaining,
  'exclusions': const <Object?>[],
  'signal_attempts': const <Object?>[],
};

List<String> _words(String file) {
  final payload = jsonDecode(
    File('protocol/fixtures/$file').readAsStringSync(),
  ) as Map<String, Object?>;
  return (payload['reasons']! as List).cast<String>();
}
