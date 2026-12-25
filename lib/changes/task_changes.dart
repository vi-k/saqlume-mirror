import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'line_place.dart' show ChangeBounds, FileRename;

/// Whose changes are shown.
@immutable
sealed class ChangesOf {
  const ChangesOf();
}

/// Those of task [number] of [project] (task 452).
final class ChangesOfTask extends ChangesOf {
  const ChangesOfTask(this.project, this.number);

  final String project;
  final int number;

  @override
  bool operator ==(Object other) =>
      other is ChangesOfTask &&
      other.project == project &&
      other.number == number;

  @override
  int get hashCode => Object.hash(project, number);
}

/// Those of a session (task 453): [key] is its conversation's name in the
/// helper's store, `AgentSession.changesKey`.
final class ChangesOfSession extends ChangesOf {
  const ChangesOfSession(this.key);

  final String key;

  @override
  bool operator ==(Object other) =>
      other is ChangesOfSession && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// What parts a task's work into stretches (task 452), or a session's (task
/// 453), as the helper says it in `describe_task_changes`.
enum ChangeEdge {
  /// A session took the task.
  start,

  /// A round of review was handed out.
  review,

  /// The owner sent the work back or asked for a change at a gate.
  rework,

  /// The owner wrote to the session.
  message,

  /// The session took a task of the tracker, or holds others than before.
  task,

  /// The task was closed or put off; the session left the copy its work
  /// stayed in.
  end;

  static ChangeEdge? tryParse(Object? word) =>
      values.where((edge) => edge.name == word).firstOrNull;
}

/// How much a stretch of a task's work changed.
@immutable
final class ChangeCount {
  const ChangeCount({this.files = 0, this.added = 0, this.removed = 0});

  factory ChangeCount.fromJson(Map<String, Object?> json) => ChangeCount(
    files: _whole(json['files']),
    added: _whole(json['added']),
    removed: _whole(json['removed']),
  );

  /// Of [files] together, the task's documents among them, as the helper
  /// counts a stretch.
  factory ChangeCount.of(Iterable<ChangedFile> files) {
    var count = 0, added = 0, removed = 0;
    for (final file in files) {
      count++;
      added += file.added;
      removed += file.removed;
    }
    return ChangeCount(files: count, added: added, removed: removed);
  }

  final int files, added, removed;

  @override
  bool operator ==(Object other) =>
      other is ChangeCount &&
      other.files == files &&
      other.added == added &&
      other.removed == removed;

  @override
  int get hashCode => Object.hash(files, added, removed);
}

/// Where a stretch begins or ends: what parted the work there, on which
/// stage, after which round or packet of the owner's comments, and when.
typedef ChangePoint = ({
  ChangeEdge edge,
  String? stage,
  int? round,
  bool returned,
  int? packet,
  DateTime at,
});

/// A stretch of a task's work between two of its boundaries.
@immutable
final class ChangeStretch {
  const ChangeStretch({
    required this.from,
    required this.to,
    required this.start,
    required this.end,
    required this.count,
    this.shared = false,
    this.bare = false,
    this.joined = false,
    this.missed = false,
    this.cut = false,
    this.lost = false,
    this.said = '',
    this.saidCut = false,
    this.saidOf,
    this.comments = 0,
    this.tasks = const [],
    this.folder,
    this.continued = false,
  });

  static ChangeStretch? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final start = _pointOf(json, '');
    final from = json['from'];
    if (from is! int || start == null) return null;
    return ChangeStretch(
      from: from,
      to: switch (json['to']) {
        final int to => to,
        _ => null,
      },
      start: start,
      end: _pointOf(json, 'to_'),
      count: ChangeCount.fromJson(json),
      shared: json['shared'] == true,
      bare: json['bare'] == true,
      joined: json['joined'] == true,
      missed: json['missed'] == true,
      cut: json['cut'] == true,
      lost: json['lost'] == true,
      said: switch (json['said']) {
        final String said => said,
        _ => '',
      },
      saidCut: json['said_cut'] == true,
      saidOf: switch (json['said_of']) {
        final int of => of,
        _ => null,
      },
      comments: _whole(json['comments']),
      tasks: switch (json['tasks']) {
        final List<Object?> tasks => List.unmodifiable(tasks.whereType<int>()),
        _ => const [],
      },
      folder: switch (json['folder']) {
        final String folder => folder,
        _ => null,
      },
      continued: json['continued'] == true,
    );
  }

  static ChangePoint? _pointOf(Map<String, Object?> json, String prefix) {
    final edge = ChangeEdge.tryParse(json['${prefix}kind']);
    final at = json['${prefix}at'];
    if (edge == null || at is! int) return null;
    return (
      edge: edge,
      stage: switch (json['${prefix}stage']) {
        final String stage => stage,
        _ => null,
      },
      round: switch (json['${prefix}round']) {
        final int round => round,
        _ => null,
      },
      returned: json['${prefix}returned'] == true,
      packet: switch (json['${prefix}packet']) {
        final int packet => packet,
        _ => null,
      },
      at: DateTime.fromMillisecondsSinceEpoch(at * 1000),
    );
  }

  /// The ids of the boundaries it is between; [to] is null for the task's
  /// copy as it is now.
  final int from;
  final int? to;

  final ChangePoint start;
  final ChangePoint? end;
  final ChangeCount count;

  /// Others worked in the same folder: their changes are here too.
  final bool shared;

  /// What was not committed at one of its ends is not known.
  final bool bare;

  /// A boundary inside it was not kept, and two stretches are one.
  final bool joined;

  /// The boundaries right before it have no state: what a session did after
  /// them is not known.
  final bool missed;

  /// The state at one of its ends was not kept: what was done past the one
  /// it has is not in it.
  final bool cut;

  /// Git no longer has what it is told by.
  final bool lost;

  /// The owner's words a session's stretch begins at, their beginning alone
  /// where all of them were too long to send ([saidCut]).
  final String said;
  final bool saidCut;

  /// The number of those words in the Conversation, of all it ever had.
  final int? saidOf;

  /// How many comments on the changes the owner sent, where the stretch
  /// begins with them.
  final int comments;

  /// The tasks a session held through the stretch.
  final List<int> tasks;

  /// The copy it is of, where a session's work stands in several.
  final String? folder;

  /// The work after the same words as the stretch before, in another copy.
  final bool continued;

  /// Whether the session's work under a message changed nothing: it folds
  /// with its like. Not the last: it may yet change something.
  bool get idle =>
      start.edge == ChangeEdge.message &&
      to != null &&
      count.files == 0 &&
      !lost;
}

/// What the helper says of the changes of a task or a session: the stretches
/// of its work, the whole of it, and where the files' texts are read.
@immutable
final class TaskChanges {
  const TaskChanges({
    this.stretches = const [],
    this.total,
    this.uncommitted,
    this.uncommittedShared = false,
    this.old = false,
    this.reviewsOnly = false,
    this.lost = false,
    this.code = true,
    this.unnamed = false,
    this.closed = false,
    this.repository = '',
    this.objects = '',
    this.alternates = '',
    this.copy,
    this.takesComments = false,
    this.renames,
    this.project,
    this.record,
    this.earlier = const [],
    this.late = false,
    this.missed = false,
  });

  factory TaskChanges.fromJson(Map<String, Object?> json) {
    String text(String key) => switch (json[key]) {
      final String value => value,
      _ => '',
    };
    // A session has a whole for each copy its work stayed in, a task one.
    final totals = [
      if (json['totals'] case final List<Object?> totals)
        for (final total in totals) ?ChangeStretch.tryFromJson(total),
    ];
    return TaskChanges(
      record: switch (json['record']) {
        final String record => record,
        _ => null,
      },
      project: switch (json['project']) {
        final String project => project,
        _ => null,
      },
      earlier: List.unmodifiable(totals.take(math.max(0, totals.length - 1))),
      late: json['late'] == true,
      missed: json['missed'] == true,
      stretches: List.unmodifiable([
        if (json['stretches'] case final List<Object?> stretches)
          for (final stretch in stretches) ?ChangeStretch.tryFromJson(stretch),
      ]),
      total: totals.lastOrNull ?? ChangeStretch.tryFromJson(json['total']),
      uncommitted: switch (json['uncommitted']) {
        final Map<String, Object?> count => ChangeCount.fromJson(count),
        _ => null,
      },
      uncommittedShared: switch (json['uncommitted']) {
        final Map<String, Object?> said => said['shared'] == true,
        _ => false,
      },
      old: json['old'] == true,
      reviewsOnly: json['reviews_only'] == true,
      lost: json['lost'] == true,
      code: json['code'] != false,
      unnamed: json['unnamed'] == true,
      closed: json['closed'] == true,
      repository: text('repository'),
      objects: text('objects'),
      alternates: text('alternates'),
      copy: switch (json['copy']) {
        final String copy => copy,
        _ => null,
      },
      takesComments: json['line_comments'] == true,
      renames: switch (json['renames']) {
        final List<Object?> renames => List.unmodifiable([
          for (final rename in renames)
            if (rename case {
              'from': final int from,
              'was': final String was,
              'now': final String now,
            })
              (
                from: from,
                to: switch (rename['to']) {
                  final int to => to,
                  _ => null,
                },
                was: was,
                now: now,
              ),
        ]),
        _ => null,
      },
    );
  }

  final List<ChangeStretch> stretches;

  /// The whole task; null where its rounds of review are all there is.
  final ChangeStretch? total;

  /// What the copy has not committed; null with no copy at work.
  final ChangeCount? uncommitted;

  /// Others are at work in the copy: their changes are in [uncommitted] too.
  final bool uncommittedShared;

  /// The task began before the helper kept changes.
  final bool old;

  /// Only the stretches between rounds of review could be put together.
  final bool reviewsOnly;

  /// The task was at work, and its states were not kept: there are no two of
  /// them to compare.
  final bool lost;

  /// Whether there is code at all: the project has a repository.
  final bool code;

  /// The project has several repositories, and no session said which copy of
  /// which the task is done in; with [closed] none will any more.
  final bool unnamed, closed;

  /// The folder git runs in, and the folders of objects the texts are in.
  final String repository, objects, alternates;

  /// The task's working copy.
  final String? copy;

  /// Whether the helper takes the owner's comments on the lines (task 382).
  final bool takesComments;

  /// The files renamed between the boundaries; null when not asked for.
  final List<FileRename>? renames;

  /// The project whose tracker has the tasks a session held.
  final String? project;

  /// The name of what is kept of a session: another once it is begun anew,
  /// in another project or after it was forgotten. Null for a task's, and
  /// for a session nothing is kept of.
  final String? record;

  /// The wholes of a session's work in the copies it left it in; [total] is
  /// the one where it goes on.
  final List<ChangeStretch> earlier;

  /// The session worked before the helper kept its changes.
  final bool late;

  /// A session has boundaries, and no state at any: nothing can be shown.
  final bool missed;

  /// The whole [choice] is of.
  ChangeStretch? wholeOf(ChangesWhole choice) => choice.from == null
      ? total
      : earlier.where((whole) => whole.from == choice.from).firstOrNull;

  /// The boundary to open by each of the owner's messages after which the
  /// session changed something, by the number of the message in the
  /// Conversation ([ChangeStretch.saidOf]).
  Map<int, int> get afterMessages => {
    for (final stretch in stretches.reversed)
      if (stretch.saidOf case final of? when stretch.count.files > 0)
        of: stretch.from,
  };

  /// Whether the stretches from the place [a] to the place [b] are of one
  /// copy: a session that left its work in a copy began anew in the next.
  bool isUnbroken(int a, int b) {
    if (record == null) return true;
    for (var at = a; at < b; at++) {
      if (stretches[at].to != stretches[at + 1].from) return false;
    }
    return true;
  }

  /// The boundaries of the work, in order.
  ChangeBounds get bounds {
    final bounds = <({int id, DateTime at})>[];
    void add(int id, DateTime at) {
      if (bounds.lastOrNull?.id != id) bounds.add((id: id, at: at));
    }

    for (final stretch in stretches) {
      add(stretch.from, stretch.start.at);
      if ((stretch.to, stretch.end) case (final to?, final end?)) {
        add(to, end.at);
      }
    }
    return bounds;
  }

  /// The stretch [from] begins, or null.
  int? _placeOf(int from) {
    final at = stretches.indexWhere((stretch) => stretch.from == from);
    return at < 0 ? null : at;
  }

  /// [choice] as this list has it: itself while what it names is here,
  /// what [ChangesNear] looks for, and else the whole task, or the last
  /// stretch where there is no whole.
  ChangesChoice settled(ChangesChoice choice) {
    switch (choice) {
      case ChangesWhole() when wholeOf(choice) != null:
        return choice;
      case ChangesUncommitted() when uncommitted != null:
        return choice;
      case ChangesStretches(:final first, :final last):
        final a = _placeOf(first), b = _placeOf(last);
        if (a != null && b != null && a <= b && isUnbroken(a, b)) return choice;
      case ChangesNear():
        if (choice.of(stretches) case final near?) {
          return ChangesStretches(near.from, near.from);
        }
      case _:
    }
    if (total != null || stretches.isEmpty) return const ChangesWhole();
    return ChangesStretches(stretches.last.from, stretches.last.from);
  }

  /// The stretches [choice] is of, in order; none for the uncommitted and
  /// the whole.
  List<ChangeStretch> chosen(ChangesChoice choice) => switch (choice) {
    ChangesStretches(:final first, :final last) => [
      if ((_placeOf(first), _placeOf(last)) case (final a?, final b?)
          when a <= b)
        ...stretches.sublist(a, b + 1),
    ],
    _ => const [],
  };

  /// The two boundaries [choice] is between.
  ({int from, int? to})? rangeOf(ChangesChoice choice) {
    if (choice is ChangesWhole) {
      return switch (wholeOf(choice)) {
        final total? => (from: total.from, to: total.to),
        null => null,
      };
    }
    final of = chosen(choice);
    return of.isEmpty ? null : (from: of.first.from, to: of.last.to);
  }

  /// The part of the work the two boundaries are of, or null when it is not
  /// here: [to] null for the task's copy as it was then.
  ChangesChoice? choiceBetween(int from, int? to) {
    if (total case final total? when total.from == from && total.to == to) {
      return const ChangesWhole();
    }
    if (earlier.any((whole) => whole.from == from && whole.to == to)) {
      return ChangesWhole(from);
    }
    final first = _placeOf(from);
    if (first == null) return null;
    if (to == null) return ChangesStretches(from, stretches.last.from);
    final last = stretches.indexWhere((stretch) => stretch.to == to);
    return last < first ? null : ChangesStretches(from, stretches[last].from);
  }

  /// What is to be said of [choice]: others' work in the folder, what is not
  /// known of its ends, a boundary lost before it, inside it or at its end.
  ({bool shared, bool bare, bool joined, bool missed, bool cut}) notesOf(
    ChangesChoice choice,
  ) {
    final of = choice is ChangesWhole ? [?wholeOf(choice)] : chosen(choice);
    return (
      shared: choice is ChangesUncommitted
          ? uncommittedShared
          : of.any((stretch) => stretch.shared),
      bare: of.any((stretch) => stretch.bare),
      joined: of.any((stretch) => stretch.joined),
      missed: of.any((stretch) => stretch.missed),
      cut: of.any((stretch) => stretch.cut),
    );
  }

  /// Whether git no longer has what [choice] is told by.
  bool isLost(ChangesChoice choice) => switch (choice) {
    ChangesWhole() => wholeOf(choice)?.lost ?? false,
    _ => chosen(choice).any((stretch) => stretch.lost),
  };
}

/// Which part of a task's work its tab shows.
@immutable
sealed class ChangesChoice {
  const ChangesChoice();

  /// As a tab keeps it over a restart ([ChangesSpot]).
  String get written;

  static ChangesChoice parse(String? written) {
    if (written == 'uncommitted') return const ChangesUncommitted();
    if (written?.split('-') case ['whole', final from]) {
      return ChangesWhole(int.tryParse(from));
    }
    if (written?.split('-') case [final first, final last]) {
      if ((int.tryParse(first), int.tryParse(last)) case (
        final first?,
        final last?,
      )) {
        return ChangesStretches(first, last);
      }
    }
    return const ChangesWhole();
  }
}

/// The whole task or session: in the copy it works in, or in the one it left
/// whose whole begins at [from].
final class ChangesWhole extends ChangesChoice {
  const ChangesWhole([this.from]);

  final int? from;

  @override
  String get written => from == null ? 'whole' : 'whole-$from';

  @override
  bool operator ==(Object other) => other is ChangesWhole && other.from == from;

  @override
  int get hashCode => Object.hash(ChangesWhole, from);
}

/// What is not committed.
final class ChangesUncommitted extends ChangesChoice {
  const ChangesUncommitted();

  @override
  String get written => 'uncommitted';

  @override
  bool operator ==(Object other) => other is ChangesUncommitted;

  @override
  int get hashCode => (ChangesUncommitted).hashCode;
}

/// The stretches in a row that the boundaries [first] to [last] begin.
final class ChangesStretches extends ChangesChoice {
  const ChangesStretches(this.first, this.last);

  final int first, last;

  @override
  String get written => '$first-$last';

  @override
  bool operator ==(Object other) =>
      other is ChangesStretches && other.first == first && other.last == last;

  @override
  int get hashCode => Object.hash(first, last);
}

/// The stretch after an entry of the task's feed, asked for by its button:
/// after round [round] of the review of [stage], its result told [at], or
/// after the owner's word of [at], or after their comments of packet
/// [packet]. Never kept: [TaskChanges.settled] finds the stretch.
final class ChangesNear extends ChangesChoice {
  const ChangesNear.review({
    required this.stage,
    required int this.round,
    this.at,
  }) : packet = null,
       from = null;

  const ChangesNear.rework(DateTime this.at)
    : stage = null,
      round = null,
      packet = null,
      from = null;

  const ChangesNear.packet(int this.packet)
    : stage = null,
      round = null,
      at = null,
      from = null;

  /// The stretch the boundary [from] begins, as the Conversation knows it:
  /// it may be newer than the tab's list.
  const ChangesNear.from(int this.from)
    : stage = null,
      round = null,
      packet = null,
      at = null;

  final String? stage;
  final int? round, packet, from;
  final DateTime? at;

  /// How far from the entry the boundary may stand: the feed keeps minutes.
  static const _near = Duration(minutes: 2);

  ChangeStretch? of(List<ChangeStretch> stretches) {
    if (from case final from?) {
      return stretches.where((one) => one.from == from).firstOrNull;
    }
    if (packet case final packet?) {
      return stretches.where((one) => one.start.packet == packet).lastOrNull;
    }
    final at = this.at;
    if (round != null) {
      final rounds = stretches.where(
        (one) =>
            one.start.edge == ChangeEdge.review &&
            one.start.stage == stage &&
            one.start.round == round,
      );
      // The task returned, its rounds are counted anew: the round is the
      // last begun before its result.
      final begun = at == null
          ? rounds
          : rounds.where((one) => !one.start.at.isAfter(at.add(_near)));
      return begun.lastOrNull ?? rounds.firstOrNull;
    }
    if (at != null) {
      Duration off(ChangeStretch one) => one.start.at.difference(at).abs();
      ChangeStretch? best;
      for (final one in stretches) {
        if (one.start.edge != ChangeEdge.rework || off(one) > _near) continue;
        if (best == null || off(one) < off(best)) best = one;
      }
      return best;
    }
    return null;
  }

  @override
  String get written => 'whole';

  @override
  bool operator ==(Object other) =>
      other is ChangesNear &&
      other.stage == stage &&
      other.round == round &&
      other.packet == packet &&
      other.from == from &&
      other.at == at;

  @override
  int get hashCode => Object.hash(stage, round, packet, from, at);
}

enum FileChange { added, modified, deleted, renamed }

/// One file a part of a task's work changed.
@immutable
final class ChangedFile {
  const ChangedFile({
    required this.path,
    required this.change,
    this.oldPath,
    this.added = 0,
    this.removed = 0,
    this.old,
    this.now,
    this.document = false,
    this.mixed = false,
    this.binary = false,
    this.large = false,
  });

  static ChangedFile? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final path = json['path'];
    final change = FileChange.values
        .where((change) => change.name == json['status'])
        .firstOrNull;
    if (path is! String || change == null) return null;
    String? text(String key) => switch (json[key]) {
      final String value => value,
      _ => null,
    };
    return ChangedFile(
      path: path,
      change: change,
      oldPath: text('old_path'),
      added: _whole(json['added']),
      removed: _whole(json['removed']),
      old: text('old'),
      now: text('new'),
      document: json['document'] == true,
      mixed: json['mixed'] == true,
      binary: json['binary'] == true,
      large: json['large'] == true,
    );
  }

  final String path;
  final FileChange change;
  final String? oldPath;
  final int added, removed;

  /// The blobs of its texts before and after; null where it is not.
  final String? old, now;

  /// One of the task's own documents, not of the project's files.
  final bool document;

  /// Others' changes are among those shown.
  final bool mixed;

  /// It has no lines to compare.
  final bool binary;

  /// A new file too large for the helper to have kept.
  final bool large;

  /// What it is known by from one answer to the next.
  String get key => document ? 'task:$path' : path;

  @override
  bool operator ==(Object other) =>
      other is ChangedFile &&
      other.path == path &&
      other.change == change &&
      other.oldPath == oldPath &&
      other.added == added &&
      other.removed == removed &&
      other.old == old &&
      other.now == now &&
      other.document == document &&
      other.mixed == mixed &&
      other.binary == binary &&
      other.large == large;

  @override
  int get hashCode => Object.hash(path, change, old, now, document);
}

/// Where a tab of changes was left: which part of the work, which file, and
/// the place in it. [written] is what the window keeps over a restart.
@immutable
final class ChangesSpot {
  const ChangesSpot({
    this.choice = const ChangesWhole(),
    this.file,
    this.place,
  });

  /// Reads what [written] wrote; a spot at the start for anything else.
  factory ChangesSpot.parse(String? written, {int? place}) {
    if (written == null || !written.startsWith('?')) {
      return const ChangesSpot();
    }
    final Map<String, String> said;
    try {
      said = Uri.splitQueryString(written.substring(1));
    } on Object {
      return const ChangesSpot();
    }
    return ChangesSpot(
      choice: ChangesChoice.parse(said['part']),
      file: said['file'],
      place: said['file'] == null ? null : place,
    );
  }

  final ChangesChoice choice;

  /// The file's [ChangedFile.key].
  final String? file;

  /// The source offset at its top.
  final int? place;

  String get written {
    final file = this.file;
    return '?part=${choice.written}'
        '${file == null ? '' : '&file=${Uri.encodeQueryComponent(file)}'}';
  }
}

int _whole(Object? value) => value is int && value > 0 ? value : 0;
