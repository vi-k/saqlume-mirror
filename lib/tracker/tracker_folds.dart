/// What a task's feed folds away (task 449): the notes that only say how the
/// work goes stand in one row for each stay on a stage, and a question that
/// ended says so on its card alone. «Лента задачи должна быть историей, по
/// которой видно, что происходило» (the owner's task 449, 2026-12-23). The
/// design is `docs/records/2026-12-23-feed-folds-design.md`.
library;

import 'tracker_model.dart';
import 'tracker_page.dart';
import 'tracker_questions.dart';

/// What a row or a card of the feed is known by while it is open: when the
/// entry it stands at was written, and its text. Another entry deleted
/// leaves it theirs, and the tracker writes several notes in one second.
typedef TrackerFoldKey = (String at, String text);

/// The [TrackerFoldKey] of [entry].
TrackerFoldKey trackerFoldKey(TrackerEntry entry) => (entry.at, entry.text);

/// A row of the feed that service notes are folded into.
final class TrackerFold {
  const TrackerFold({
    required this.index,
    required this.at,
    required this.key,
    required this.stage,
    required this.count,
  });

  /// The entry it stands at: in place of a session's step onto a stage,
  /// under the owner's return to one, before the first note of a run of them
  /// on no stage.
  final int index;

  /// When that entry was written.
  final String at;
  final TrackerFoldKey key;

  /// The key of the stage it names; null for a run of notes on no stage.
  final String? stage;

  /// How many entries it opens; none, and it only names its stage.
  final int count;
}

/// What the feed of a task folds.
final class TrackerFolds {
  const TrackerFolds({
    required this.rows,
    required this.of,
    required this.told,
    required this.ended,
  });

  /// The rows by the entry each stands at, and by each entry folded into it.
  final Map<int, TrackerFold> rows, of;

  /// The notes that ended a question whose card is in the feed: the card
  /// says it, and they are not shown.
  final Set<int> told;

  /// When the questions ended, by question.
  final Map<int, String> ended;
}

/// What the feed of [task] folds. The owner's words to a session's console
/// ([TrackerEntry.typed]) neither fold nor part two notes: shown or not, the
/// rows are the same.
TrackerFolds trackerFoldsOf(TrackerTask task) {
  final entries = task.entries;
  final cards = trackerQuestionsOf(task);
  final ends = trackerQuestionEndsOf(task);
  final ended = <int, String>{};
  final told = <int>{};
  for (final (index, entry) in entries.indexed) {
    if (entry.author != 'note') continue;
    if (trackerQuestionEndOf(entry.text) case (:final question, end: _)?) {
      ended[question] = entry.at;
      if (cards.containsKey(question)) told.add(index);
    }
  }

  bool folds(TrackerEntry entry) {
    if (entry.author != 'note') return false;
    if (trackerQuestionOf(entry.text) case final question?) {
      // Asked and never answered, it is a step of the work; waiting for the
      // owner or answered by them, it is not.
      return switch (trackerQuestionStateOf(task.item, question.number, ends)) {
        TrackerOfferState.withdrawn || TrackerOfferState.lapsed => true,
        _ => false,
      };
    }
    return trackerNotePart(entry.text) == TrackerNotePart.service;
  }

  // The rows as they are gathered: the entry each stands at, its stage, and
  // the entries folded into it.
  final gathered = <({int index, String? stage, List<int> folded})>[];
  // Whether the last row takes the next service note: a stage's always, a
  // run's till an entry on show.
  var takes = false;
  for (final (index, entry) in entries.indexed) {
    if (entry.typed || told.contains(index)) continue;
    final note = entry.author == 'note';
    if (note) {
      final stage =
          trackerNoteStage(entry.text) ?? trackerNoteReturned(entry.text);
      if (stage != null) {
        gathered.add((index: index, stage: stage, folded: []));
        takes = true;
        continue;
      }
    }
    if (folds(entry)) {
      if (!takes) gathered.add((index: index, stage: null, folded: []));
      takes = true;
      gathered.last.folded.add(index);
    } else if (gathered.isNotEmpty && gathered.last.stage == null) {
      takes = false;
    }
  }

  final rows = <int, TrackerFold>{}, of = <int, TrackerFold>{};
  for (final (:index, :stage, :folded) in gathered) {
    final row = TrackerFold(
      index: index,
      at: entries[index].at,
      key: trackerFoldKey(entries[index]),
      stage: stage,
      count: folded.length,
    );
    rows[index] = row;
    for (final at in folded) {
      of[at] = row;
    }
  }
  return TrackerFolds(rows: rows, of: of, told: told, ended: ended);
}
