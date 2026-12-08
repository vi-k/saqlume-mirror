import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/native/native_control.dart';
import 'console_launch.dart';
import 'shell_place.dart' show isTerminalId;

/// How an agent's bottom terminal was left: open or not, and its height:
/// in its rows once dragged, else as a share of the centre's height below
/// the console's edge.
@immutable
final class BottomPlace {
  const BottomPlace({required this.open, required this.share, this.lines});

  final bool open;

  /// Its share of the height below: until it is dragged, and for one kept
  /// before [lines] were.
  final double share;

  /// Its height in the rows of the console's type, whatever the window's
  /// height, as History's page keeps its lines: «терминал тоже переведи на строки» (the owner, 2026-12-02).
  /// None, at [share].
  final int? lines;

  /// Its share of [below] in rows [row] high: of its [lines], a hair over
  /// them so that whole rows keep every one, or its [share]; no more than
  /// [BottomMemory.mostShare].
  double shareIn(double below, double row) {
    final lines = this.lines;
    if (lines == null || below <= 0) return share;
    return math.min((lines * row + 0.01) / below, BottomMemory.mostShare);
  }

  @override
  bool operator ==(Object other) =>
      other is BottomPlace &&
      other.open == open &&
      other.share == share &&
      other.lines == lines;

  @override
  int get hashCode => Object.hash(open, share, lines);

  @override
  String toString() =>
      'BottomPlace(${open ? 'open' : 'closed'}, $share, ${lines ?? '-'} lines)';
}

/// Where the memory is kept: the host's defaults, one JSON string.
abstract interface class BottomStore {
  Future<String?> read();
  Future<void> write(String memory);
}

/// The memory kept in the app's defaults, through the host.
final class NativeBottomStore implements BottomStore {
  const NativeBottomStore(this._native);

  final NativeControl _native;

  @override
  Future<String?> read() => _native.bottomTerminals();

  @override
  Future<void> write(String memory) => _native.rememberBottomTerminals(memory);
}

/// The bottom terminal of each agent as the owner left it, by job,
/// `lines` once dragged:
///
/// ```json
/// {"jobs": {"<job>": {"open": true, "share": 0.33, "lines": 12, "at": "<ISO>"}}}
/// ```
///
/// Read back, a terminal is closed at the share it was left at: it opens,
/// and its shell starts, when the owner opens it again.
///
/// The newest [keptJobs] are kept, by when they were last changed; a job
/// Claude Code no longer keeps is dropped when the memory is read. What does
/// not read is an empty memory, and a write the host refuses leaves the
/// memory of this run: the window comes up whatever was written last time.
final class BottomMemory extends ChangeNotifier {
  /// An empty memory over [store], as when nothing was ever written.
  BottomMemory({
    required BottomStore store,
    DateTime Function() clock = DateTime.now,
  }) : this._(store, clock, {});

  BottomMemory._(this._store, this._clock, this._jobs);

  static const keptJobs = 200;
  static const defaultShare = 1 / 3;
  static const leastShare = 0.15;
  static const mostShare = 0.85;

  final BottomStore _store;
  final DateTime Function() _clock;
  final Map<String, _Kept> _jobs;

  /// Reads the store; [jobExists] is asked for every job of the right shape,
  /// and for every terminal of the window ([isTerminalId]).
  static Future<BottomMemory> load(
    BottomStore store, {
    required bool Function(String job) jobExists,
    DateTime Function() clock = DateTime.now,
  }) async {
    String? text;
    try {
      text = await store.read();
    } catch (_) {
      text = null;
    }
    return BottomMemory._(store, clock, _decode(text, jobExists));
  }

  /// Closed at a third for a job never seen.
  BottomPlace of(String job) =>
      _jobs[job]?.place ?? const BottomPlace(open: false, share: defaultShare);

  /// [job]'s terminal as it is now; what is not said stays as it was. The
  /// share is held between [leastShare] and [mostShare].
  void remember(String job, {bool? open, double? share, int? lines}) {
    final before = of(job);
    _jobs.remove(job);
    _jobs[job] = _Kept(
      BottomPlace(
        open: open ?? before.open,
        share: _held(share ?? before.share),
        lines: lines ?? before.lines,
      ),
      _clock().toUtc(),
    );
    _trim(_jobs);
    notifyListeners();
    unawaited(_store.write(_encode()).onError((_, _) {}));
  }

  String _encode() => jsonEncode({
    'jobs': {
      for (final MapEntry(key: job, value: kept) in _jobs.entries)
        job: {
          'open': kept.place.open,
          'share': kept.place.share,
          'lines': ?kept.place.lines,
          'at': kept.at.toIso8601String(),
        },
    },
  });

  static Map<String, _Kept> _decode(
    String? text,
    bool Function(String job) jobExists,
  ) {
    final jobs = <String, _Kept>{};
    if (text == null || text.isEmpty) return jobs;
    final Object? value;
    try {
      value = jsonDecode(text);
    } on FormatException {
      return jobs;
    }
    if (value is! Map || value['jobs'] is! Map) return jobs;
    for (final MapEntry(key: job, value: entry)
        in (value['jobs'] as Map).entries) {
      // A terminal of the window's while codex was in it, as a job's.
      final named = job is String && (isJobName(job) || isTerminalId(job));
      if (!named || entry is! Map) continue;
      final open = entry['open'];
      final share = entry['share'];
      final at = entry['at'];
      final lines = switch (entry['lines']) {
        final int lines when lines > 0 => lines,
        _ => null,
      };
      if (open is! bool || share is! num || at is! String) continue;
      final moment = DateTime.tryParse(at);
      if (moment == null || !jobExists(job)) continue;
      // Closed whatever it was: a shell is not started for a terminal the
      // owner has not opened in this run, by his word of 2026-10-22, «не
      // "буди" нижние терминалы, пока пользователь не откроет».
      jobs[job] = _Kept(
        // The `todo` of a build with the console's panel, whether that
        // panel was open, is not read: the panel is gone.
        BottomPlace(open: false, share: _held(share.toDouble()), lines: lines),
        moment.toUtc(),
      );
    }
    _trim(jobs);
    return jobs;
  }

  /// The newest [keptJobs] by their moment, the rest forgotten.
  static void _trim(Map<String, _Kept> jobs) {
    if (jobs.length <= keptJobs) return;
    final order = jobs.keys.toList()
      ..sort((a, b) {
        final byTime = jobs[b]!.at.compareTo(jobs[a]!.at);
        return byTime != 0 ? byTime : a.compareTo(b);
      });
    for (final job in order.skip(keptJobs)) {
      jobs.remove(job);
    }
  }

  static double _held(double share) =>
      share.isNaN ? defaultShare : share.clamp(leastShare, mostShare);
}

final class _Kept {
  const _Kept(this.place, this.at);

  final BottomPlace place;
  final DateTime at;
}
