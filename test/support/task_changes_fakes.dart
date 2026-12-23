import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:saqlume/changes/task_changes.dart';
import 'package:saqlume/changes/task_changes_book.dart';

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

  /// The answers wait for it.
  Future<void>? holding;

  /// The texts wait for it.
  Future<void>? reading;
  Object? failure;

  bool _connected = true;
  int _mark = 0;

  /// What is told of each folder watched.
  final watches = <String, StreamController<String>>{};

  void moved() {
    _mark++;
    notifyListeners();
  }

  void connection({required bool on}) {
    _connected = on;
    notifyListeners();
  }

  TaskChangesBook book({ChangesSpot spot = const ChangesSpot()}) =>
      TaskChangesBook(
        project: '/project',
        number: 13,
        summary: () async {
          summaries++;
          if (failure case final failure?) throw failure;
          return summary;
        },
        files: ({between, required offset}) async {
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
          return texts.containsKey(id)
              ? texts[id]
              : utf8.encode('text of $id\n');
        },
        watch: (folder) =>
            (watches[folder] ??= StreamController.broadcast(sync: true)).stream,
        spot: spot,
      );
}
