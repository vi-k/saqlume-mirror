import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'host_asks.dart';
import 'review_answer.dart';
import 'review_link.dart';
import 'worktree_list.dart';

/// What is known of a request: its [state] as last answered, [at] when, and
/// the [trouble] of the last ask where it brought none. All null before the
/// first answer.
typedef ReviewSeen = ({
  ReviewState? state,
  DateTime? at,
  ReviewTrouble? trouble,
});

const ReviewSeen _unseen = (state: null, at: null, trouble: null);

/// A link of a request on the screen ([ReviewStates.claim]).
abstract interface class ReviewClaim {
  /// The link has left the screen.
  void release();
}

/// The states of the requests the window shows links of, asked of GitHub and
/// GitLab while the owner sees them (task 645).
///
/// A link in several places is one entry and one ask. An entry with a claim
/// is asked again every [moving] while its checks go, every [still] else, a
/// request that is over and the link of a closed task by the link's card
/// alone ([askByCard]). GitHub gives a stranger sixty asks an hour: without a
/// login it is asked every [unsigned], and no more than [strangerAsks] an
/// hour for all links. Nothing is written to the disk.
class ReviewStates {
  ReviewStates({HostAsks? asks, this.glance = glanced})
    : _asks = asks ?? HostAsks();

  /// See [looked].
  final Duration glance;

  final HostAsks _asks;
  final _entries = <ReviewLink, _Entry>{};
  final _pausedUntil = <String, DateTime>{};
  final _asking = <String, int>{};
  final _strangerAsks = <DateTime>[];
  Timer? _next;
  Timer? _glance;
  var _inSight = true;

  static const moving = Duration(minutes: 1);
  static const still = Duration(minutes: 5);
  static const unsigned = Duration(minutes: 15);
  static const glanced = Duration(milliseconds: 300);
  static const pause = Duration(minutes: 5);
  static const login = Duration(minutes: 1);
  static const failed = [
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];
  static const atOnce = 4;
  static const strangerAsks = 40;

  /// What one look at a request without a login costs of GitHub's sixty.
  static const _strangerCost = 3;

  /// What is known of [link].
  ValueListenable<ReviewSeen> of(ReviewLink link) => _entry(link).seen;

  /// Until when the server of [link] asked to be left alone; null when it may
  /// be asked. A link not asked of yet has no other word of why.
  DateTime? waitsUntil(ReviewLink link) {
    final until = _pausedUntil[link.server];
    return until != null && until.isAfter(clock.now()) ? until : null;
  }

  /// Says that [link] is drawn, till the claim is released. [seen] says
  /// whether the owner can see it there, and is read when an ask is due, never
  /// while the window is built: until it does, nothing is asked.
  ReviewClaim claim(ReviewLink link, {required bool Function() seen}) {
    final claim = _Claim(this, _entry(link), seen);
    claim._entry.claims.add(claim);
    looked();
    return claim;
  }

  /// A link has come into sight or left it: what is due of those seen is
  /// asked, a moment after the first word of it, for a list on the move says
  /// so at every frame.
  void looked() {
    if (_inSight) _glance ??= Timer(glance, _plan);
  }

  /// Whether the window is where the owner can see it: nothing is asked
  /// while it is not.
  set inSight(bool value) {
    if (_inSight == value) return;
    _inSight = value;
    _plan();
  }

  /// The owner is back in the window: a login made in a terminal meanwhile
  /// is looked for at once.
  void returned() {
    _asks.tokens.lookAgain();
    final now = clock.now();
    for (final entry in _entries.values) {
      if (entry.wantsLogin) entry.loginDue = now;
    }
    _plan();
  }

  /// The card of [link] is open: asks for its state where what is known is
  /// old.
  void askByCard(ReviewLink link) {
    final entry = _entry(link);
    if (!_isDue(entry, clock.now())) return;
    entry.byCard = true;
    _plan();
  }

  void dispose() {
    _next?.cancel();
    _glance?.cancel();
    _next = _glance = null;
    _inSight = false;
  }

  _Entry _entry(ReviewLink link) =>
      _entries.putIfAbsent(link, () => _Entry(link));

  bool _isDue(_Entry entry, DateTime now) =>
      !_momentOf(entry).isAfter(now) && !entry.asking;

  /// When the site of [entry] is next asked, by what it asked of everyone.
  DateTime _siteMoment(_Entry entry) {
    final paused = _pausedUntil[entry.link.server];
    final due = entry.due;
    return paused != null && due.isBefore(paused) ? paused : due;
  }

  /// When [entry] is next looked at, by the site or by its login.
  DateTime _momentOf(_Entry entry) {
    final due = _siteMoment(entry);
    final loginDue = entry.wantsLogin ? entry.loginDue : null;
    return loginDue != null && loginDue.isBefore(due) ? loginDue : due;
  }

  /// Starts what is due and wakes at the next that will be.
  void _plan() {
    _next?.cancel();
    _glance?.cancel();
    _next = _glance = null;
    if (!_inSight) return;
    final now = clock.now();
    DateTime? soonest;
    for (final entry in _entries.values) {
      if (entry.asking || !entry.wanted) continue;
      var moment = _momentOf(entry);
      // Out of sight: [looked] says when that changes, and a look now and
      // then is for a change nobody said.
      if (!moment.isAfter(now) && !entry.inSight) moment = now.add(moving);
      if (moment.isAfter(now)) {
        if (soonest == null || moment.isBefore(soonest)) soonest = moment;
      } else if ((_asking[entry.link.server] ?? 0) < atOnce) {
        // One over the number waits for an answer, which plans anew.
        unawaited(_look(entry, now));
      }
    }
    if (soonest != null) _next = Timer(soonest.difference(now), _plan);
  }

  Future<void> _look(_Entry entry, DateTime now) async {
    final link = entry.link;
    entry
      ..asking = true
      ..byCard = false;
    _asking.update(link.server, (n) => n + 1, ifAbsent: () => 1);
    try {
      await _ask(entry, now);
    } finally {
      entry.asking = false;
      _asking.update(link.server, (n) => n - 1);
      _plan();
    }
  }

  Future<void> _ask(_Entry entry, DateTime started) async {
    final link = entry.link;
    final _Entry(:seen) = entry;
    try {
      final token = await _asks.tokens.of(link.host, link.server);
      if (token == null && _siteMoment(entry).isAfter(started)) {
        // It was the login's turn alone, and there is still none.
        entry.loginDue = clock.now().add(login);
        return;
      }
      // What a stranger was told to wait for does not hold the owner.
      if (token != null && entry.stranger) _pausedUntil.remove(link.server);
      entry.stranger = token == null;
      final stranger = token == null && link.host == RepoHost.gitHub;
      if (stranger) _spend();
      final state = await askReview(_asks, link);
      final now = clock.now();
      seen.value = (state: state, at: now, trouble: null);
      entry
        ..failures = 0
        ..loginDue = now.add(login)
        ..due = now.add(
          stranger
              ? unsigned
              : state.moves
              ? moving
              : still,
        );
    } on Object catch (error) {
      final now = clock.now();
      final trouble = switch (error) {
        ReviewRefused(:final trouble) => trouble,
        _ => ReviewTrouble.noAnswer,
      };
      // The kind alone: an answer's words are the owner's work.
      debugPrint(
        'review: ${error is ReviewRefused ? error : error.runtimeType}',
      );
      if (error case ReviewRefused(
        trouble: ReviewTrouble.limited,
        :final until,
      )) {
        _pausedUntil[link.server] = until != null && until.isAfter(now)
            ? until
            : now.add(pause);
      }
      entry
        ..due = now.add(switch (trouble) {
          ReviewTrouble.noAnswer =>
            failed[entry.failures.clamp(0, failed.length - 1)],
          _
              when link.host == RepoHost.gitHub &&
                  trouble == ReviewTrouble.noLogin =>
            unsigned,
          _ => still,
        })
        ..loginDue = now.add(login)
        ..failures = trouble == ReviewTrouble.noAnswer ? entry.failures + 1 : 0;
      seen.value = (
        state: seen.value.state,
        at: seen.value.at,
        trouble: trouble,
      );
    }
  }

  /// Counts a look without a login against the hour's; throws when it is
  /// spent.
  void _spend() {
    final now = clock.now();
    _strangerAsks.removeWhere(
      (at) => !at.add(const Duration(hours: 1)).isAfter(now),
    );
    if ((_strangerAsks.length + 1) * _strangerCost > strangerAsks) {
      throw ReviewRefused(
        ReviewTrouble.limited,
        until: _strangerAsks.first.add(const Duration(hours: 1)),
      );
    }
    _strangerAsks.add(now);
  }
}

final class _Entry {
  _Entry(this.link);

  final ReviewLink link;
  final seen = ValueNotifier<ReviewSeen>(_unseen);
  final claims = <_Claim>{};
  var asking = false;

  /// Its card has asked for it.
  var byCard = false;
  var failures = 0;
  DateTime due = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? loginDue;

  /// Whether it was last asked without a login.
  var stranger = false;

  /// Whether a login would change the answer: a stranger sees less, or
  /// nothing.
  bool get wantsLogin =>
      stranger || seen.value.trouble == ReviewTrouble.loginRefused;

  /// Whether the owner sees it: its card, or a link of it.
  bool get inSight => byCard || claims.any((claim) => claim._seen());

  /// Whether anything asks for it: its card, or a link drawn of a request not
  /// over.
  bool get wanted =>
      byCard || (claims.isNotEmpty && !(seen.value.state?.over ?? false));
}

final class _Claim implements ReviewClaim {
  _Claim(this._states, this._entry, this._seen);

  final ReviewStates _states;
  final _Entry _entry;
  final bool Function() _seen;

  @override
  void release() {
    if (_entry.claims.remove(this)) _states._plan();
  }
}

/// The ones the window shows.
final reviewStates = ReviewStates();
