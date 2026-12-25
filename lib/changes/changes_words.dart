import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';

import '../app/formatting.dart';
import '../core/ipc/helper_client.dart' show HelperProtocolException;
import '../l10n/app_localizations.dart';
import 'task_changes.dart';
import 'task_changes_book.dart';

/// The name of the stage of the tracker [key] is, for a stretch's name.
typedef StageNames = String Function(String key);

/// What [stretch] is called: by the boundary it begins with, and the first
/// one, which begins with the task's taking, by the boundary it goes up to.
/// [time] stands after the name where the name alone could be of several.
({String name, String? time}) changeStretchName(
  AppLocalizations words,
  ChangeStretch stretch, {
  required bool first,
  required StageNames stageName,
}) {
  String kindOf(ChangePoint point) =>
      point.stage == 'design' ? 'design' : 'code';
  String at(String name, ChangePoint point) => switch (point.stage) {
    final stage? => '$name · ${stageName(stage)}',
    null => name,
  };
  final start = stretch.start;
  final time = formatTimeNear(words, start.at, now: clock.now());
  return switch (start.edge) {
    ChangeEdge.review => (
      name: words.changesAfterReview(kindOf(start), start.round ?? 1),
      time: null,
    ),
    ChangeEdge.rework => (
      name: at(
        start.packet != null
            ? words.changesAfterComments
            : start.returned
            ? words.changesAfterReturn
            : words.changesAfterAsk,
        start,
      ),
      time: time,
    ),
    _ when !first => (name: words.changesAgain, time: time),
    _ => (
      name: switch (stretch.end) {
        null => words.changesSinceStart,
        final end => switch (end.edge) {
          ChangeEdge.review => words.changesUntilReview(kindOf(end)),
          ChangeEdge.rework when end.packet != null =>
            words.changesUntilComments,
          ChangeEdge.rework => words.changesUntilRework,
          _ => words.changesUntilEnd,
        },
      },
      time: null,
    ),
  };
}

/// What [stretch] of a session's work is called (task 453): by the owner's
/// message it begins with, its first words, or by the tasks the session held.
({String name, String? time}) changeSessionStretchName(
  AppLocalizations words,
  ChangeStretch stretch,
) {
  // As much as a row could ever show.
  final said = stretch.said.characters
      .take(300)
      .string
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final name = stretch.tasks.isNotEmpty
      ? stretch.tasks.map((task) => '#$task').join(', ')
      : stretch.comments > 0
      ? words.lineCommentsPacket(stretch.comments)
      : said.isEmpty
      ? words.changesMessageBare
      : said;
  return (
    name: switch (stretch.folder) {
      final folder? when stretch.continued => '${lastFolderOf(folder)} · $name',
      _ => name,
    },
    time: formatTimeNear(words, stretch.start.at, now: clock.now()),
  );
}

/// The last name of the path [folder].
String lastFolderOf(String folder) =>
    folder.split('/').where((part) => part.isNotEmpty).lastOrNull ?? folder;

/// What the changes of [book] are called and why they are not read: said by
/// their list in the right panel and by the file in the centre alike.
final class ChangesWords {
  const ChangesWords(this.words, this.book, this.stageName);

  final AppLocalizations words;
  final TaskChangesBook book;
  final StageNames stageName;

  bool get isSession => book.of is ChangesOfSession;

  /// The helper does not know the question.
  bool get isOld => switch (book.problem) {
    HelperProtocolException(code: 'unknown_request') => true,
    // One that keeps those of tasks alone refuses to be asked of a session.
    HelperProtocolException(code: 'invalid_request') => isSession,
    _ => false,
  };

  /// Git no longer has what the part chosen is told by.
  bool get isLost => book.changes?.isLost(book.choice) ?? false;

  /// Why nothing new is read, or null.
  String? get trouble {
    if (!book.connected) return words.changesNoHelper;
    if (isOld) {
      return isSession ? words.changesOldHelperSession : words.changesOldHelper;
    }
    return switch (book.problem) {
      null => null,
      HelperProtocolException(:final message) => words.changesProblem(message),
      final other => words.changesProblem('$other'),
    };
  }

  /// The part chosen in words: its name, or the first and the last of
  /// several.
  String choice(TaskChanges changes) {
    String said(ChangeStretch stretch) {
      final (:name, :time) = nameOf(changes, stretch);
      return time == null ? name : '$name, $time';
    }

    return switch (book.choice) {
      ChangesUncommitted() => words.changesUncommitted,
      ChangesStretches() => switch (changes.chosen(book.choice)) {
        [] => whole(null),
        [final one] => said(one),
        [final first, ..., final last] => '${said(first)} — ${said(last)}',
      },
      final ChangesWhole one => whole(changes.wholeOf(one)),
      ChangesNear() => whole(null),
    };
  }

  /// The whole of the work, [of] a copy where a session's stands in several.
  String whole(ChangeStretch? of) => !isSession
      ? words.changesWhole
      : switch (of?.folder) {
          final folder? =>
            '${words.changesWholeSession} · ${lastFolderOf(folder)}',
          null => words.changesWholeSession,
        };

  ({String name, String? time}) nameOf(
    TaskChanges changes,
    ChangeStretch stretch,
  ) => isSession
      ? changeSessionStretchName(words, stretch)
      : changeStretchName(
          words,
          stretch,
          first: identical(stretch, changes.stretches.firstOrNull),
          stageName: stageName,
        );

  /// The copy the part shown is of.
  String? folderOf(TaskChanges changes) => switch (book.choice) {
    final ChangesWhole whole => changes.wholeOf(whole)?.folder ?? changes.copy,
    ChangesStretches() =>
      changes.chosen(book.choice).firstOrNull?.folder ?? changes.copy,
    _ => changes.copy,
  };
}
