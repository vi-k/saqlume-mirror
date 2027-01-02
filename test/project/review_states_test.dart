import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/review_answer.dart';
import 'package:saqlume/project/review_link.dart';
import 'package:saqlume/project/review_states.dart';

import '../support/host_doubles.dart';

ReviewLink _merge(int number, {String server = 'gitlab.com'}) =>
    reviewLink(Uri.parse('https://$server/a/b/-/merge_requests/$number'))!;

ReviewLink _pull(int number) =>
    reviewLink(Uri.parse('https://github.com/o/r/pull/$number'))!;

ReviewClaim _seen(ReviewStates states, ReviewLink link) =>
    states.claim(link, seen: () => true);

String _said({String state = 'opened', String? ci = 'SUCCESS'}) => jsonEncode({
  'data': {
    'project': {
      'mergeRequest': {
        'title': 't',
        'state': state,
        'draft': false,
        'conflicts': false,
        'detailedMergeStatus': 'MERGEABLE',
        'headPipeline': ci == null ? null : {'status': ci},
      },
    },
  },
});

void main() {
  final start = DateTime(2027, 1, 2, 15);

  /// Runs [body] on hand-held time, with a GitLab signed in to that answers
  /// [_said].
  void timed(
    void Function(FakeAsync async, HostDouble host, ReviewStates states) body,
  ) => fakeAsync(
    (async) => withClock(async.getClock(start), () {
      final host = HostDouble((_, _) async => hostSaid(_said()))
        ..tools.logins['gitlab.com'] = 'glpat-FAKE';
      final states = ReviewStates(asks: host.asks, glance: Duration.zero);
      body(async, host, states);
      states.dispose();
    }),
  );

  test('a link in three places is one ask, again every five minutes, every '
      'minute while its checks go', () {
    timed((async, host, states) {
      final claims = [for (var i = 0; i < 3; i++) _seen(states, _merge(1))];
      async.elapse(Duration.zero);
      expect(host.asked, hasLength(1));
      expect(states.of(_merge(1)).value.state?.ci, ReviewCi.passed);
      expect(states.of(_merge(1)).value.at, start);
      async.elapse(const Duration(minutes: 4, seconds: 59));
      expect(host.asked, hasLength(1));
      host.answer = (_, _) async => hostSaid(_said(ci: 'RUNNING'));
      async.elapse(const Duration(seconds: 1));
      expect(host.asked, hasLength(2));
      async.elapse(const Duration(minutes: 1));
      expect(host.asked, hasLength(3));

      // A push after the green: no pipeline yet, and no tick either.
      host.answer = (_, _) async => hostSaid(_said(ci: null));
      async.elapse(const Duration(minutes: 1));
      expect(reviewSign(states.of(_merge(1)).value.state!), ReviewSign.open);

      claims[0].release();
      claims[1].release();
      async.elapse(const Duration(minutes: 5));
      expect(host.asked, hasLength(5));
      claims[2]
        ..release()
        ..release();
      async.elapse(const Duration(hours: 1));
      expect(host.asked, hasLength(5));
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('a window out of sight asks nothing, and what is old at once when '
      'it is back', () {
    timed((async, host, states) {
      _seen(states, _merge(1));
      async.elapse(Duration.zero);
      states.inSight = false;
      async.elapse(const Duration(hours: 1));
      expect(host.asked, hasLength(1));
      states.inSight = true;
      async.elapse(Duration.zero);
      expect(host.asked, hasLength(2));
      states.inSight = false;
      async.elapse(const Duration(minutes: 1));
      states.inSight = true;
      async.elapse(Duration.zero);
      expect(host.asked, hasLength(2));
    });
  });

  test('a request that is over is asked of by its card alone; so is a link '
      'nobody claims', () {
    timed((async, host, states) {
      host.answer = (_, _) async => hostSaid(_said(state: 'merged'));
      _seen(states, _merge(1));
      async.elapse(const Duration(hours: 1));
      expect(host.asked, hasLength(1));
      states.askByCard(_merge(1));
      async.elapse(Duration.zero);
      expect(host.asked, hasLength(2));
      states.askByCard(_merge(1));
      async.elapse(const Duration(minutes: 1));
      expect(host.asked, hasLength(2));

      states.askByCard(_merge(2));
      async.elapse(const Duration(hours: 1));
      expect(host.asked, hasLength(3));
    });
  });

  test('no more than four asks of a server at a time', () {
    timed((async, host, states) {
      var open = 0;
      var most = 0;
      host.answer = (_, _) async {
        open++;
        if (open > most) most = open;
        await Future<void>.delayed(const Duration(seconds: 1));
        open--;
        return hostSaid(_said());
      };
      for (var i = 1; i <= 10; i++) {
        _seen(states, _merge(i));
      }
      async.elapse(const Duration(seconds: 10));
      expect(host.asked, hasLength(10));
      expect(most, 4);
    });
  });

  test('a server that asked to wait is left alone, all its links; the last '
      'state stays', () {
    timed((async, host, states) {
      _seen(states, _merge(1));
      async.elapse(Duration.zero);
      host.answer = (_, _) async =>
          hostSaid('', code: 429, headers: {'retry-after': '1200'});
      async.elapse(const Duration(minutes: 5));
      expect(host.asked, hasLength(2));
      final seen = states.of(_merge(1)).value;
      expect(seen.trouble, ReviewTrouble.limited);
      expect((seen.state?.ci, seen.at), (ReviewCi.passed, start));
      _seen(states, _merge(2));
      states.askByCard(_merge(3));
      async.elapse(const Duration(minutes: 19));
      expect(host.asked, hasLength(2));
      host.answer = (_, _) async => hostSaid(_said());
      async.elapse(const Duration(minutes: 1));
      expect(host.asked.length, greaterThanOrEqualTo(4));
      expect(states.of(_merge(1)).value.trouble, isNull);
    });
  });

  test('with no network it asks after one, two and five minutes', () {
    timed((async, host, states) {
      host.answer = (_, _) => throw StateError('offline');
      _seen(states, _merge(1));
      final times = <int>[];
      for (var minute = 0; minute <= 14; minute++) {
        final before = host.asked.length;
        async
          ..elapse(minute == 0 ? Duration.zero : const Duration(minutes: 1))
          ..flushMicrotasks();
        if (host.asked.length > before) times.add(minute);
      }
      expect(times, [0, 1, 3, 8, 13]);
      expect(states.of(_merge(1)).value, (
        state: null,
        at: null,
        trouble: ReviewTrouble.noAnswer,
      ));
    });
  });

  test('a server with no login is asked of its login alone, and asked once '
      'there is one', () {
    timed((async, host, states) {
      final link = _merge(1, server: 'git.example.com');
      _seen(states, link);
      async.elapse(const Duration(minutes: 10));
      expect(host.asked, isEmpty);
      expect(states.of(link).value.trouble, ReviewTrouble.noLogin);
      host.tools.logins['git.example.com'] = 'glpat-NEW';
      async.elapse(const Duration(minutes: 1));
      expect(host.asked, hasLength(1));
      expect(states.of(link).value.trouble, isNull);
    });
  });

  test('a login made in a terminal is taken as the owner comes back', () {
    timed((async, host, states) {
      final link = _merge(1, server: 'git.example.com');
      _seen(states, link);
      async.elapse(Duration.zero);
      host.tools.logins['git.example.com'] = 'glpat-NEW';
      async.elapse(const Duration(seconds: 5));
      expect(host.asked, isEmpty);
      states.returned();
      async.elapse(Duration.zero);
      expect(host.asked, hasLength(1));
    });
  });

  test('GitHub without a login is asked every fifteen minutes, no more than '
      'forty asks an hour, and a login ends the wait', () {
    timed((async, host, states) {
      host.answer = (uri, body) async => hostSaid(
        body != null
            ? '{"data": {"repository": {"pullRequest": '
                  '{"title": "t", "state": "OPEN"}}}}'
            : uri.path.contains('/pulls/')
            ? '{"state": "open", "title": "t", "mergeable": null, '
                  '"head": {"sha": "abcdef1234"}}'
            : '{}',
      );
      _seen(states, _pull(1));
      async.elapse(const Duration(minutes: 14));
      // Its conflict is being worked out, and still it waits.
      expect(host.asked, hasLength(3));
      async.elapse(const Duration(minutes: 1));
      expect(host.asked, hasLength(6));
      for (var i = 2; i <= 30; i++) {
        _seen(states, _pull(i));
      }
      async.elapse(const Duration(minutes: 30));
      expect(host.asked, hasLength(39));
      expect(states.of(_pull(30)).value.state, isNull);
      expect(states.waitsUntil(_pull(30)), start.add(const Duration(hours: 1)));

      host.tools.gitHub = 'gho_NEW';
      async.elapse(const Duration(minutes: 2));
      expect(states.of(_pull(30)).value.state?.signedIn, isTrue);
      expect(states.waitsUntil(_pull(30)), isNull);
      expect(host.asked.skip(39).every((ask) => ask.body != null), isTrue);
    });
  });
}
