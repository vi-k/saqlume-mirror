/// What the window knows of a tracker's saving to its remote, and the rule
/// that reads it: task 88, «Что сохранено» of
/// `docs/records/2026-12-15-tracker-saving-design.md`.
///
/// Two marks say what the remote holds: the window's own, the last push it
/// saw confirmed, and git's, the last `update by push` of the remote branch's
/// reflog, which a push from a terminal or a session leaves. The window's
/// note keeps its own mark and the reflog's entry it has already accounted
/// for, so that the rule never compares clocks.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../core/model/window_values.dart';

/// A commit the remote was told to hold, and when.
@immutable
final class TrackerPushMark {
  const TrackerPushMark({required this.commit, required this.time});

  final String commit;
  final DateTime time;

  static TrackerPushMark? fromJson(Object? json) => switch (json) {
    {'commit': final String commit, 'time': final String time} =>
      switch (DateTime.tryParse(time)) {
        final at? => TrackerPushMark(commit: commit, time: at),
        null => null,
      },
    _ => null,
  };

  Map<String, Object?> toJson() => {
    'commit': commit,
    'time': time.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is TrackerPushMark &&
      other.commit == commit &&
      other.time.isAtSameMomentAs(time);

  @override
  int get hashCode => Object.hash(commit, time.microsecondsSinceEpoch);

  @override
  String toString() => 'TrackerPushMark($commit, $time)';
}

/// Where a tracker is saved to, as the note keeps it: the SHA-256 of its
/// push addresses and the branch, never the addresses, which may carry a
/// token.
String trackerSavingTarget(Iterable<String> addresses, String branch) => sha256
    .convert(utf8.encode([...addresses, '', branch].join('\n')))
    .toString();

/// The window's note of what it saved, `info/saqlume-saved.json` in the
/// tracker's git directory.
@immutable
final class TrackerSavingNote {
  const TrackerSavingNote({
    required this.target,
    this.seen,
    this.own,
    this.refused = false,
  });

  /// The target the note is about ([trackerSavingTarget]).
  final String target;

  /// The reflog's last `update by push` as it stood when the target was
  /// last taken up or a push of the window's began; null when there was
  /// none, or when the window has never looked: then every push of the
  /// reflog counts.
  final TrackerPushMark? seen;

  /// The window's own last push the remote confirmed.
  final TrackerPushMark? own;

  /// The remote refused the window's last push as holding changes this
  /// history lacks.
  final bool refused;

  /// The note of [target] from what [read] gave, ready for the rule: the
  /// note itself when it is about [target]; one that takes [target] up from
  /// now on when it is about another, its marks no longer saying anything,
  /// with [push] as seen; and one with nothing seen, trusting the reflog
  /// whole, when there was none.
  static TrackerSavingNote lookingAt(
    TrackerSavingNote? read, {
    required String target,
    required TrackerPushMark? push,
  }) => switch (read) {
    null => TrackerSavingNote(target: target),
    final note when note.target == target => note,
    _ => TrackerSavingNote(target: target, seen: push),
  };

  /// After a push of the window's that the remote took: [mark] is the own
  /// mark, [seen] the reflog's entry from its start.
  TrackerSavingNote saved(TrackerPushMark mark, {TrackerPushMark? seen}) =>
      TrackerSavingNote(target: target, seen: seen, own: mark);

  /// After a push of the window's the remote refused as holding changes
  /// this history lacks: what it held before is not known to be there.
  TrackerSavingNote refusedAt({TrackerPushMark? seen}) =>
      TrackerSavingNote(target: target, seen: seen, refused: true);

  /// The note as the file keeps it: `to`, the target; `seen`, the reflog's
  /// entry; `commit` and `time`, the own mark; `refused`.
  static TrackerSavingNote? fromJson(Object? json) => switch (json) {
    {'to': final String target} => TrackerSavingNote(
      target: target,
      seen: TrackerPushMark.fromJson(json['seen']),
      own: TrackerPushMark.fromJson(json),
      refused: json['refused'] == true,
    ),
    _ => null,
  };

  Map<String, Object?> toJson() => {
    'to': target,
    'seen': ?seen?.toJson(),
    ...?own?.toJson(),
    if (refused) 'refused': true,
  };

  /// The note in [file], or null when there is none or it does not read.
  static Future<TrackerSavingNote?> read(File file) async {
    try {
      return fromJson(jsonDecode(await file.readAsString()));
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Writes the note to [file] whole or not at all: into a file beside it,
  /// then renamed over it.
  Future<void> write(File file) async {
    final beside = File('${file.path}.saqlume-new');
    await beside.writeAsString(jsonEncode(toJson()), flush: true);
    await beside.rename(file.path);
  }

  @override
  bool operator ==(Object other) =>
      other is TrackerSavingNote &&
      other.target == target &&
      other.seen == seen &&
      other.own == own &&
      other.refused == refused;

  @override
  int get hashCode => Object.hash(target, seen, own, refused);
}

/// What the remote is known to hold, by the rule of the design: the
/// reflog's last push when the note has not accounted for it, else nothing
/// known while the remote refused, else the window's own mark.
///
/// [foreign] says the remote holds changes this history lacks; [mark] is
/// null then, and when nothing was ever saved.
typedef TrackerSavedMark = ({TrackerPushMark? mark, bool foreign});

TrackerSavedMark trackerSavedMark(
  TrackerSavingNote note, {
  required TrackerPushMark? push,
}) {
  if (push != null && push != note.seen) return (mark: push, foreign: false);
  if (note.refused) return (mark: null, foreign: true);
  return (mark: note.own, foreign: false);
}

/// How a tracker stands against its remote.
enum TrackerSavedShape {
  /// The remote holds the history's head.
  saved,

  /// There is something new, unsaved for less than [WindowNumber.unsavedAfter].
  fresh,

  /// Something new has waited for longer than [WindowNumber.unsavedAfter].
  stale,

  /// Nothing is known to have been saved.
  never,

  /// The remote holds changes this history lacks.
  foreign,
}

/// The shape of a tracker whose head is [head], against [saved]; [firstUnsaved]
/// is when the first commit after its mark was made, null when not known.
/// Something new waits for [WindowNumber.unsavedAfter] before the window
/// reminds of it: a day, by the owner's word of 2026-12-15, «напоминать через
/// сутки».
TrackerSavedShape trackerSavedShape(
  TrackerSavedMark saved, {
  required String head,
  required DateTime? firstUnsaved,
  required DateTime now,
  WindowValues values = const WindowValues(),
}) {
  if (saved.foreign) return TrackerSavedShape.foreign;
  final mark = saved.mark;
  if (mark == null) return TrackerSavedShape.never;
  if (mark.commit == head) return TrackerSavedShape.saved;
  if (firstUnsaved != null &&
      now.difference(firstUnsaved) > values.time(WindowNumber.unsavedAfter)) {
    return TrackerSavedShape.stale;
  }
  return TrackerSavedShape.fresh;
}
