/// The projects with a tracker the helper knows, as the words of another
/// name their tasks: `tez#41` is the task 41 of the project tez (the owner's
/// task 527). The helper's `tracker_directory`, read again when the
/// snapshot's `trackerDirectoryMark` moves.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

/// One project of the [TrackerDirectory].
@immutable
final class TrackerNeighbour {
  const TrackerNeighbour({
    required this.project,
    required this.names,
    required this.numbers,
    required this.routines,
  });

  /// The path of its main checkout.
  final String project;

  /// Its short name, when it has one, and its folder's.
  final List<String> names;

  /// The numbers of its tasks, live and archived: ranges, ascending, both
  /// ends in.
  final List<(int, int)> numbers;

  /// The keys of its routines, live and closed.
  final Set<String> routines;

  /// Whether its tracker has task [number].
  bool knows(int number) =>
      numbers.any((range) => range.$1 <= number && number <= range.$2);
}

@immutable
final class TrackerDirectory {
  const TrackerDirectory._(this.projects, this._said);

  /// The helper's answer; throws a [FormatException] or a [TypeError] for
  /// one of another shape.
  factory TrackerDirectory.fromJson(Map<String, Object?> json) {
    final projects = json['projects']! as List<Object?>;
    return TrackerDirectory._([
      for (final row in projects.cast<Map<String, Object?>>())
        TrackerNeighbour(
          project: row['project']! as String,
          names: List.unmodifiable(
            (row['names']! as List<Object?>).cast<String>(),
          ),
          numbers: List.unmodifiable([
            for (final range in row['numbers']! as List<Object?>)
              switch (range) {
                [final int first, final int last] => (first, last),
                _ => throw const FormatException('not a range of numbers'),
              },
          ]),
          routines: Set.unmodifiable(
            (row['routines']! as List<Object?>).cast<String>(),
          ),
        ),
    ], jsonEncode(projects));
  }

  final List<TrackerNeighbour> projects;

  /// The projects as the helper said them: equal words, equal directories.
  final String _said;

  /// The project at the path [project], or null.
  TrackerNeighbour? of(String project) =>
      projects.where((known) => known.project == project).firstOrNull;

  @override
  bool operator ==(Object other) =>
      other is TrackerDirectory && other._said == _said;

  @override
  int get hashCode => _said.hashCode;
}
