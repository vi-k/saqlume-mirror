/// A task's number in the words of a feed or a conversation, as `#12`,
/// made a link to its tab: «нужен вариант печати номера задачи так, чтобы,
/// встречая его, ты мог его разворачивать - выводить название и оборачивать
/// ссылкой, как это делается в Jira» (the owner, 2026-11-28). The link shows
/// the number alone, without the title: «оставить ссылкой, но выводить
/// только в виде #NNN» (the owner's task 159, 2026-12-06). The sessions
/// write the number alone.
library;

import 'package:flutter/foundation.dart';

import '../markdown/md_doc.dart' show MdNumberLinks;
import 'routine_key.dart';
import 'tracker_model.dart';

const _scheme = 'saqlume-task:';
const _routineScheme = 'saqlume-routine:';

/// The numbers [project]'s tracker knows, live and archived: which `#N`
/// a page makes a link ([links]). Equal sets of numbers are equal, so a
/// title changed alone draws no page anew: «бери отложенное в бэклог» (the
/// owner, task 159, 2026-12-06).
@immutable
final class TrackerKnownNumbers {
  /// The numbers of [list]'s items and of [archive]'s rows read; once for
  /// the same two read ([trackerKnownNumbers]).
  factory TrackerKnownNumbers(TrackerList list, TrackerArchiveRows? archive) =>
      TrackerKnownNumbers._(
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
      );

  const TrackerKnownNumbers._(this.project, this.numbers, this.routines);

  final String project;

  /// Ascending, each once.
  final List<int> numbers;

  /// The keys of the routines, live and closed (task 426).
  final Set<String> routines;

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
  /// alone, read where the page's Markdown tells prose from code and
  /// other links ([MdNumberLinks]).
  MdNumberLinks get links => MdNumberLinks(
    (number) => knows(number) ? trackerTaskAddress(number) : null,
    routine: (key) =>
        routines.contains(key) ? trackerRoutineAddress(key) : null,
    key: this,
  );

  @override
  bool operator ==(Object other) =>
      other is TrackerKnownNumbers &&
      other.project == project &&
      listEquals(other.numbers, numbers) &&
      setEquals(other.routines, routines);

  @override
  int get hashCode => Object.hash(
    project,
    Object.hashAll(numbers),
    Object.hashAllUnordered(routines),
  );
}

final _known = Expando<(TrackerArchiveRows?, TrackerKnownNumbers)>();

/// [TrackerKnownNumbers] of [list] and [archive], made once while both are
/// the same objects: a page asks on every change of the book, and a big
/// archive costs a sort (codex's review of task 159, finding 8).
TrackerKnownNumbers trackerKnownNumbers(
  TrackerList list,
  TrackerArchiveRows? archive,
) {
  if (_known[list] case (final read, final known)
      when identical(read, archive)) {
    return known;
  }
  final known = TrackerKnownNumbers(list, archive);
  _known[list] = (archive, known);
  return known;
}

/// The address of the link a task's number [number] becomes.
String trackerTaskAddress(int number) => '$_scheme$number';

/// The address of the link a routine's key [key] becomes (task 426).
String trackerRoutineAddress(String key) => '$_routineScheme$key';

/// The key of the routine [address] names, or null when it names none.
String? trackerRoutineOfAddress(String address) {
  if (!address.startsWith(_routineScheme)) return null;
  final key = address.substring(_routineScheme.length);
  return routineKeyProblem(key) == null ? key : null;
}

/// The number of the task [address] names, or null when it names none.
int? trackerTaskOfAddress(String address) {
  if (!address.startsWith(_scheme)) return null;
  final digits = address.substring(_scheme.length);
  if (!_number.hasMatch(digits)) return null;
  return int.tryParse(digits);
}

final _number = RegExp(r'^[1-9][0-9]*$');
