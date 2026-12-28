import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:saqlume/changes/line_comments.dart';
import 'package:saqlume/changes/line_comments_book.dart';
import 'package:saqlume/changes/line_drafts.dart';
import 'package:saqlume/changes/line_place.dart';
import 'package:saqlume/changes/task_changes.dart';
import 'package:saqlume/changes/task_changes_book.dart';
import 'package:saqlume/core/model/window_values.dart';

/// When boundary [id] of [summaryJson] was made.
DateTime edgeTime(int id) =>
    DateTime(2026, 12, 10, 9).add(Duration(minutes: 37 * id));

/// What the helper answers of a task's changes: taken, its design reviewed,
/// returned by the owner, and asked for a change again, as many of these as
/// [boundaries] says; the last stretch goes on.
Map<String, Object?> summaryJson({int boundaries = 3}) {
  const edges = [
    {'kind': 'start'},
    {'kind': 'review', 'stage': 'design', 'round': 1},
    {'kind': 'rework', 'stage': 'trial', 'returned': true},
    {'kind': 'rework', 'stage': 'trial'},
    {'kind': 'review', 'stage': 'review', 'round': 2},
    {'kind': 'rework', 'stage': 'acceptance', 'packet': 3},
  ];
  int at(int id) => edgeTime(id).millisecondsSinceEpoch ~/ 1000;
  return {
    'stretches': [
      for (var id = 1; id <= boundaries; id++)
        {
          'from': id,
          'at': at(id),
          ...edges[id - 1],
          'to': id == boundaries ? null : id + 1,
          if (id < boundaries) ...{
            'to_at': at(id + 1),
            for (final MapEntry(:key, :value) in edges[id].entries)
              'to_$key': value,
          },
          'files': id,
          'added': id * 10,
          'removed': id - 1,
        },
    ],
    'total': {
      'from': 1,
      'to': null,
      'kind': 'start',
      'at': at(1),
      'files': 3,
      'added': 60,
      'removed': 3,
    },
    'uncommitted': {'files': 1, 'added': 2, 'removed': 0},
    'old': false,
    'reviews_only': false,
    'code': true,
    'repository': '/repository',
    'objects': '/objects',
    'alternates': '/alternates',
    'copy': '/copy',
  };
}

/// A changed file as the helper says it.
Map<String, Object?> changedFile(
  String path, {
  String status = 'modified',
  String? old,
  String? now,
  int added = 1,
  int removed = 0,
}) => {
  'path': path,
  'status': status,
  'added': added,
  'removed': removed,
  'old': ?old,
  'new': now ?? 'n-$path',
};

/// The helper, git and the disk of a book of changes, for its cases.
final class FakeChanges extends ChangeNotifier {
  Map<String, Object?> summary = summaryJson();

  /// The files of a range, `from-to`; [_usual] for one not said here.
  final rows = <String, List<Map<String, Object?>>>{};
  static final _usual = [
    changedFile('lib/a.dart', old: 'a1', now: 'a2', added: 3, removed: 1),
    changedFile('lib/b.dart', status: 'added', now: 'b1'),
    changedFile('design.md', status: 'added', now: 'd2')..['document'] = true,
  ];

  /// How many files a page has.
  int page = 100;

  /// The texts git has by blob; `text of <blob>` for one not said here.
  final texts = <String, List<int>?>{};

  /// What the files are asked of: `from-to@offset`.
  final asked = <String>[];
  int summaries = 0;

  /// What the helper knew before it was asked; null with nothing kept.
  Map<String, Object?>? kept;

  /// The summary waits for it.
  Completer<void>? working;

  /// Whether the renames were asked for, time by time.
  final askedRenames = <bool>[];

  /// The answers wait for it.
  Future<void>? holding;

  /// The texts wait for it.
  Future<void>? reading;
  Object? failure;

  bool _connected = true;
  int _mark = 0;

  /// What is told of each folder watched.
  final watches = <String, StreamController<String>>{};

  int get mark => _mark;

  void moved() {
    _mark++;
    notifyListeners();
  }

  void connection({required bool on}) {
    _connected = on;
    notifyListeners();
  }

  TaskChangesBook book({
    ChangesSpot spot = const ChangesSpot(),
    ChangesOf of = const ChangesOfTask('/project', 13),
    ValueListenable<WindowValues>? values,
  }) => TaskChangesBook(
    of: of,
    summary: ({renames = false}) async {
      summaries++;
      askedRenames.add(renames);
      if (working case final working?) await working.future;
      if (failure case final failure?) throw failure;
      return summary;
    },
    kept: () async => switch (kept) {
      final kept? => {...kept, 'kept': true},
      null => {'kept': false},
    },
    files: ({between, required offset, record}) async {
      final range = between == null
          ? 'uncommitted'
          : '${between.from}-${between.to}';
      asked.add('$range@$offset');
      if (holding case final holding?) await holding;
      final all = rows[range] ?? _usual;
      return {
        'files': all.skip(offset).take(page).toList(),
        'next': offset + page < all.length ? offset + page : null,
      };
    },
    helper: this,
    connected: () => _connected,
    mark: () => _mark,
    text: (_, id) async {
      if (reading case final reading?) await reading;
      return texts.containsKey(id) ? texts[id] : utf8.encode('text of $id\n');
    },
    watch: (folder) =>
        (watches[folder] ??= StreamController.broadcast(sync: true)).stream,
    spot: spot,
    values: values,
  );
}

/// The tracker behind the comments on [changes], for the cases of their
/// book: what was sent, whether more are taken, and what it was asked.
final class FakeLineComments {
  FakeLineComments(this.changes) {
    changes.summary['line_comments'] = true;
  }

  final FakeChanges changes;

  /// As the task's folder keeps them.
  Map<String, Object?> sent = {'packets': [], 'comments': []};
  bool takes = true, unread = false;
  int reads = 0;
  final closed = <(int, bool)>[];
  final kept = <List<String>>[];
  Object? failure;

  /// The packets sent, and what [LineCommentsBook.reader] says. With
  /// [lost] a packet gets there and its answer does not.
  final packs = <LinePack>[];
  LineCommentsReader reader = (
    to: LineCommentsTo.session,
    working: false,
    stage: null,
    stages: const [],
  );
  bool lost = false;

  /// Adds a comment on [place], of packet [packet], answered as [answer]
  /// says.
  void send(
    LinePlace place, {
    int number = 1,
    int packet = 1,
    String text = 'Why so?',
    ({bool fixed, String text})? answer,
    bool closed = false,
  }) {
    sent = {
      'packets': [
        {
          'number': packet,
          'id': 'p$packet',
          'at': edgeTime(4).millisecondsSinceEpoch ~/ 1000,
        },
      ],
      'comments': [
        ...sent['comments']! as List<Object?>,
        {
          'number': number,
          'id': 'c$number',
          'place': place.toJson(),
          'thread': [
            {'packet': packet, 'text': text},
            if (answer != null)
              {
                'packet': packet,
                'text': answer.text,
                'fixed': answer.fixed,
                'by': 's1',
                'at': edgeTime(4).millisecondsSinceEpoch ~/ 1000,
              },
          ],
          'closed': closed,
        },
      ],
    };
  }

  LineCommentsBook book(TaskChangesBook of, LineDrafts drafts) =>
      LineCommentsBook(
        changes: of,
        drafts: drafts,
        read: () async {
          reads++;
          if (failure case final failure?) throw failure;
          return (
            comments: LineComments.tryFromJson(sent)!,
            there: {
              for (final packet in sent['packets']! as List<Object?>)
                (packet! as Map<String, Object?>)['number']! as int,
            },
            takes: takes,
            unread: unread,
          );
        },
        keep: (blobs) async => kept.add(blobs),
        close: (comment, {required closed}) async {
          if (failure case final failure?) throw failure;
          this.closed.add((comment, closed));
        },
        send: (ids, {returning}) async {
          if (failure case final failure?) throw failure;
          final pack = drafts.pack(ids, returning: returning);
          packs.add(pack);
          if (lost) throw StateError('no answer');
          drafts.arrived(pack);
        },
        reader: () => reader,
        helper: changes,
        mark: () => changes.mark,
        now: () => edgeTime(5),
      );
}
