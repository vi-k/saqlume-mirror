/// A task's number in the words of a feed or a conversation, as `#12`,
/// made a link to its tab: «нужен вариант печати номера задачи так, чтобы,
/// встречая его, ты мог его разворачивать - выводить название и оборачивать
/// ссылкой, как это делается в Jira» (the owner, 2026-11-28). The link shows
/// the number alone, without the title: «оставить ссылкой, но выводить
/// только в виде #NNN» (the owner's task 159, 2026-12-06). The sessions
/// write the number alone, and a task of another project with the project's
/// name before it, `tez#41` (task 527).
library;

import 'package:flutter/foundation.dart';

import '../markdown/md_doc.dart' show MdLinkName, MdNumberLinks;
import 'routine_key.dart';
import 'tracker_directory.dart';
import 'tracker_model.dart';

const _scheme = 'saqlume-task:';
const _routineScheme = 'saqlume-routine:';

/// The numbers [project]'s tracker knows, live and archived, and the other
/// projects of [directory]: which `#N` and `tez#N` a page makes a link
/// ([links]). Equal sets of numbers are equal, so a title changed alone
/// draws no page anew: «бери отложенное в бэклог» (the
/// owner, task 159, 2026-12-06).
@immutable
final class TrackerKnownNumbers {
  /// The numbers of [list]'s items and of [archive]'s rows read; once for
  /// the same two read ([trackerKnownNumbers]).
  factory TrackerKnownNumbers(
    TrackerList list,
    TrackerArchiveRows? archive, [
    TrackerDirectory? directory,
  ]) => TrackerKnownNumbers._(
    list.project,
    [
      ...{
        for (final item in list.items) item.number,
        for (final row in archive?.rows ?? const <TrackerArchiveRow>[])
          row.number,
      },
    ]..sort(),
    {
      for (final item in list.routines) ?item.routineKey,
      for (final row in list.routineArchive) row.key,
    },
    directory,
  );

  TrackerKnownNumbers._(
    this.project,
    this.numbers,
    this.routines,
    this.directory,
  );

  final String project;

  /// Ascending, each once.
  final List<int> numbers;

  /// The keys of the routines, live and closed (task 426).
  final Set<String> routines;

  /// The projects the helper knows; null from one that says none, and a
  /// name before a number is then a word like any.
  final TrackerDirectory? directory;

  /// The names a number in [project]'s words may stand after: its own, by
  /// its folder's while the directory has no row of it, and the others'.
  late final List<MdLinkName> names = switch (directory) {
    null => const [],
    final directory => List.unmodifiable([
      for (final name in directory.of(project)?.names ?? [_folderOf(project)])
        MdLinkName(name, own: true, target: _own, routine: _ownRoutine),
      for (final other in directory.projects)
        if (other.project != project)
          for (final name in other.names)
            MdLinkName(
              name,
              own: false,
              target: (number) => other.knows(number)
                  ? trackerTaskAddress(number, project: other.project)
                  : null,
              routine: (key) => other.routines.contains(key)
                  ? trackerRoutineAddress(key, project: other.project)
                  : null,
            ),
    ]),
  };

  String? _own(int number) => knows(number) ? trackerTaskAddress(number) : null;

  String? _ownRoutine(String key) =>
      routines.contains(key) ? trackerRoutineAddress(key) : null;

  /// Whether the tracker knows task [number].
  bool knows(int number) {
    var low = 0;
    var high = numbers.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (numbers[middle] < number) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low < numbers.length && numbers[low] == number;
  }

  /// A known number written `#N` as a link to its task's tab, the number
  /// alone or with its project's name, read where the page's Markdown tells
  /// prose from code and other links ([MdNumberLinks]).
  MdNumberLinks get links =>
      MdNumberLinks(_own, routine: _ownRoutine, names: names, key: this);

  @override
  bool operator ==(Object other) =>
      other is TrackerKnownNumbers &&
      other.project == project &&
      listEquals(other.numbers, numbers) &&
      setEquals(other.routines, routines) &&
      other.directory == directory;

  @override
  int get hashCode => Object.hash(
    project,
    Object.hashAll(numbers),
    Object.hashAllUnordered(routines),
    directory,
  );
}

final _known = Expando<(TrackerArchiveRows?, TrackerKnownNumbers)>();

/// [TrackerKnownNumbers] of [list], [archive] and [directory], made once
/// while all are the same objects: a page asks on every change of the book,
/// and a big archive costs a sort (codex's review of task 159, finding 8).
TrackerKnownNumbers trackerKnownNumbers(
  TrackerList list,
  TrackerArchiveRows? archive, [
  TrackerDirectory? directory,
]) {
  if (_known[list] case (final read, final known)
      when identical(read, archive) && identical(known.directory, directory)) {
    return known;
  }
  final known = TrackerKnownNumbers(list, archive, directory);
  _known[list] = (archive, known);
  return known;
}

/// The address of the link a task's number [number] becomes: a task of the
/// page's own project, or of the one at the path [project].
String trackerTaskAddress(int number, {String? project}) =>
    '$_scheme$number${_inProject(project)}';

/// The address of the link a routine's key [key] becomes (task 426).
String trackerRoutineAddress(String key, {String? project}) =>
    '$_routineScheme$key${_inProject(project)}';

/// The name of the folder at [path].
String _folderOf(String path) => path.substring(path.lastIndexOf('/') + 1);

const _in = '?in=';

/// Brackets too, which [Uri.encodeComponent] keeps and Markdown ends a
/// link's address at.
String _inProject(String? project) => project == null
    ? ''
    : '$_in${Uri.encodeComponent(project).replaceAll('(', '%28').replaceAll(')', '%29')}';

/// The item [address] names and the path of its project, null for the
/// page's own; null when it names none. Words of a page may write any
/// address: [TrackerBook.knowsProject] says which project to open.
({TrackerRef item, String? project})? trackerItemOfAddress(String address) {
  final at = address.indexOf(_in);
  final said = at < 0 ? address : address.substring(0, at);
  final String? project;
  try {
    project = at < 0
        ? null
        : Uri.decodeComponent(address.substring(at + _in.length));
  } on ArgumentError {
    return null;
  } on FormatException {
    // Percents that are no UTF-8.
    return null;
  }
  if (project != null && project.isEmpty) return null;
  if (said.startsWith(_routineScheme)) {
    final key = said.substring(_routineScheme.length);
    return routineKeyProblem(key) == null
        ? (item: TrackerRoutineKey(key), project: project)
        : null;
  }
  if (!said.startsWith(_scheme)) return null;
  final digits = said.substring(_scheme.length);
  final number = _number.hasMatch(digits) ? int.tryParse(digits) : null;
  return number == null
      ? null
      : (item: TrackerNumber(number), project: project);
}

final _number = RegExp(r'^[1-9][0-9]*$');
