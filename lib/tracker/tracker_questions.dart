import '../console/session_words.dart' show recommendedSign;
import '../l10n/app_localizations.dart';
import '../markdown/md_text.dart' show consoleWrap;
import 'tracker_model.dart';

// The questions sessions ask the owner (task 267): kept beside the findings
// in the item's `offers`, one numbering, each with the answers the session
// offers and a field for the owner's own. See
// `docs/records/2026-12-12-awaiting-decision-design.md`.

/// A question as its entry in the feed asks it: a note whose first line is
/// `question <N> by <session>: <title>`, then an `option:` line for each
/// answer offered, `recommend: <option>[: <reason>]`, `verdict: <words>`
/// (what its judge found, task 266), `title from:` and `title to:` of a
/// proposal to rename the item (task 669), a blank line and its [text]. Whether it may go unanswered is the item's word
/// ([TrackerOfferState.may]), not the note's.
final class TrackerQuestion {
  const TrackerQuestion({
    required this.number,
    required this.by,
    required this.title,
    this.text = '',
    this.options = const [],
    this.recommended,
    this.reason,
    this.verdict,
    this.retitle,
  });

  /// Its number among the item's offers and questions, counted from 1.
  final int number;

  /// The session that asked it.
  final String by;
  final String title;
  final String text;

  /// The answers offered, none or a few: the owner may always answer in
  /// their own words.
  final List<String> options;

  /// The option the session recommends, counted from 1, and why, when it
  /// says either.
  final int? recommended;
  final String? reason;

  /// What the judge found of it, when one judged it (task 266): then
  /// [recommended] is the judge's.
  final String? verdict;

  /// The titles of a proposal to rename the item (task 669): the first
  /// option gives it the second.
  final ({String from, String to})? retitle;

  /// Whether the app asked it of a class of cases the bar of findings is
  /// silent about (task 390): only an option answers it, and the answer
  /// corrects the review's result. The helper takes no words for it. A title
  /// is a session's to propose, whatever its name (task 669).
  bool get byButton => by == trackerAppName && retitle == null;
}

/// The name the app writes under what it writes into a tracker itself: the
/// review it runs, its result, its questions (task 390).
const trackerAppName = 'Saqlume';

/// The session's name runs to the first «: », as the helper reads it.
final _questionHead = RegExp(
  r'^question ([1-9][0-9]{0,8}) by ((?:(?!: ).)+): (.*)$',
);

const _option = 'option: ';
final _recommend = RegExp(r'^recommend: ([0-9]+)(?:: (.*))?');

/// The question note [text] makes; none for any other entry's words. A
/// recommendation of no option of it is none, as the helper reads it.
TrackerQuestion? trackerQuestionOf(String text) {
  final lines = text.replaceAll('\r', '').split('\n');
  final head = _questionHead.firstMatch(lines.first.trimRight());
  if (head == null) return null;
  var at = 1;
  final options = <String>[];
  while (at < lines.length && lines[at].startsWith(_option)) {
    options.add(lines[at++].substring(_option.length));
  }
  int? recommended;
  String? reason;
  if (at < lines.length && lines[at].startsWith('recommend: ')) {
    final said = _recommend.firstMatch(lines[at++]);
    final option = int.tryParse(said?[1] ?? '');
    if (option != null && option >= 1 && option <= options.length) {
      recommended = option;
      final why = said![2]?.trim() ?? '';
      if (why.isNotEmpty) reason = why;
    }
  }
  String? verdict;
  if (at < lines.length && lines[at].startsWith(_verdict)) {
    final said = lines[at++].substring(_verdict.length).trim();
    if (said.isNotEmpty) verdict = said;
  }
  ({String from, String to})? retitle;
  if (at + 1 < lines.length &&
      lines[at].startsWith(_titleFrom) &&
      lines[at + 1].startsWith(_titleTo)) {
    retitle = (
      from: lines[at].substring(_titleFrom.length),
      to: lines[at + 1].substring(_titleTo.length),
    );
    at += 2;
  }
  return TrackerQuestion(
    number: int.parse(head[1]!),
    by: head[2]!,
    title: head[3]!.trim(),
    text: lines.skip(at).join('\n').trim(),
    options: List.unmodifiable(options),
    recommended: recommended,
    reason: reason,
    verdict: verdict,
    retitle: retitle,
  );
}

const _verdict = 'verdict: ';
const _titleFrom = 'title from: ';
const _titleTo = 'title to: ';

/// How a question ended, as its note in the feed says it.
sealed class TrackerQuestionEnd {
  const TrackerQuestionEnd();

  /// What the item says of a question that ended so.
  TrackerOfferState get state => switch (this) {
    TrackerQuestionAnswered() => TrackerOfferState.answered,
    TrackerQuestionWithdrawn() => TrackerOfferState.withdrawn,
    TrackerQuestionLapsed() => TrackerOfferState.lapsed,
  };
}

/// The owner answered [answer]: pressed the option, wrote it themselves
/// ([own]), or said it in the feed or a console, and session [by] closed
/// the question with their words.
final class TrackerQuestionAnswered extends TrackerQuestionEnd {
  const TrackerQuestionAnswered(
    this.answer, {
    this.own = false,
    this.by,
    this.quote,
  });

  final String answer;
  final bool own;
  final String? by;

  /// The owner's words session [by] closed it on, which [answer] tells in
  /// its words (codex review of task 267, finding 6).
  final String? quote;
}

/// Session [by] took the question back, for [reason].
final class TrackerQuestionWithdrawn extends TrackerQuestionEnd {
  const TrackerQuestionWithdrawn(this.by, this.reason);

  final String by;
  final String reason;
}

/// Nobody answered and the question is no longer asked: the owner accepted
/// the stage of key [stage], or, with none, closed the item ([deleted]
/// false) or deleted the question; a proposal of a title (task 669), also
/// when the title changed ([retitled]) or another was proposed ([replaced]).
final class TrackerQuestionLapsed extends TrackerQuestionEnd {
  const TrackerQuestionLapsed({
    this.stage,
    this.deleted = false,
    this.retitled = false,
    this.replaced = false,
  });

  final String? stage;
  final bool deleted;
  final bool retitled;
  final bool replaced;
}

final _questionEnd = RegExp(r'^question ([1-9][0-9]{0,8}) (.+)$');
final _optionAnswer = RegExp(r'^answered by the owner: option [1-9]: (.*)$');
final _wordAnswer = RegExp(r"^answered by (.+?) on the owner's word: (.*)$");
final _withdrawn = RegExp(r'^withdrawn by (.+?): (.*)$');
final _lapsed = RegExp(r'^lapsed: stage (.+) accepted$');

/// The question the note [text] ends, and how; none for any other entry's
/// words.
({int question, TrackerQuestionEnd end})? trackerQuestionEndOf(String text) {
  final said = text.replaceAll('\r', '').trim();
  final cut = said.indexOf('\n');
  final head = _questionEnd.firstMatch(cut < 0 ? said : said.substring(0, cut));
  if (head == null) return null;
  final how = head[2]!;
  final TrackerQuestionEnd end;
  if (how == 'answered by the owner in words:') {
    end = TrackerQuestionAnswered(
      cut < 0 ? '' : said.substring(cut + 1).trim(),
      own: true,
    );
  } else if (_optionAnswer.firstMatch(how) case final option?) {
    end = TrackerQuestionAnswered(option[1]!);
  } else if (_wordAnswer.firstMatch(how) case final word?) {
    final quote = cut < 0 ? '' : said.substring(cut + 1).trim();
    end = TrackerQuestionAnswered(
      word[2]!,
      by: word[1],
      quote: quote.isEmpty ? null : quote,
    );
  } else if (_withdrawn.firstMatch(how) case final taken?) {
    end = TrackerQuestionWithdrawn(taken[1]!, taken[2]!);
  } else if (how == 'lapsed: closed') {
    end = const TrackerQuestionLapsed();
  } else if (how == 'lapsed: deleted') {
    end = const TrackerQuestionLapsed(deleted: true);
  } else if (how == 'lapsed: title changed') {
    end = const TrackerQuestionLapsed(retitled: true);
  } else if (how == 'lapsed: another title proposed') {
    end = const TrackerQuestionLapsed(replaced: true);
  } else if (_lapsed.firstMatch(how) case final stage?) {
    end = TrackerQuestionLapsed(stage: stage[1]);
  } else {
    return null;
  }
  return (question: int.parse(head[1]!), end: end);
}

/// How the questions of [task]'s feed ended, by question, as their notes
/// say it.
Map<int, TrackerQuestionEnd> trackerQuestionEndsOf(TrackerTask task) {
  final ends = <int, TrackerQuestionEnd>{};
  for (final entry in task.entries) {
    if (entry.author != 'note') continue;
    if (trackerQuestionEndOf(entry.text) case (:final question, :final end)) {
      ends[question] = end;
    }
  }
  return ends;
}

/// The questions of [task]'s feed by their numbers, each by its first note.
Map<int, TrackerQuestion> trackerQuestionsOf(TrackerTask task) {
  final questions = <int, TrackerQuestion>{};
  for (final entry in task.entries) {
    if (entry.author != 'note') continue;
    if (trackerQuestionOf(entry.text) case final question?) {
      questions.putIfAbsent(question.number, () => question);
    }
  }
  return questions;
}

/// Where question [number] of [item] stands: as [TrackerItem.offers] says
/// it; with none said, as the note that ended it does, else asked.
TrackerOfferState trackerQuestionStateOf(
  TrackerItem item,
  int number,
  Map<int, TrackerQuestionEnd> ends,
) => item.offerState(number) ?? ends[number]?.state ?? TrackerOfferState.ask;

/// One answer of a question as it is pressed: option [option], counted from
/// 1, its [lines], the first on line [line] under the question's text.
typedef TrackerQuestionPress = ({int option, List<String> lines, int line});

/// The answers of [question] to press, [columns] cells wide, each on lines
/// of its own, wrapped as the console's grid sets them, the one its session
/// recommends after [recommendedSign]; and how many [lines] they take with
/// the field for the owner's own answer, the last. The feed and the
/// Conversation draw them so and count the card's height by it.
({List<TrackerQuestionPress> presses, int lines}) trackerQuestionPresses(
  TrackerQuestion? question,
  int columns,
) {
  final presses = <TrackerQuestionPress>[];
  var line = 0;
  for (final (index, option)
      in (question?.options ?? const <String>[]).indexed) {
    final recommended = question?.recommended == index + 1;
    final lines = consoleWrap(
      recommended ? '$recommendedSign $option' : option,
      columns,
    );
    presses.add((option: index + 1, lines: lines, line: line));
    line += lines.length;
  }
  return (presses: presses, lines: line + 1);
}

/// The tip over option [option] of [question], the one its session
/// recommends: its reason, or that it recommends it; none for any other.
String? trackerQuestionPressTip(
  AppLocalizations words,
  TrackerQuestion? question,
  int option,
) {
  if (question == null || question.recommended != option) return null;
  final judged = question.verdict != null;
  return switch (question.reason) {
    final reason? when judged => words.trackerOfferJudgeTip(reason),
    final reason? => words.trackerOfferRecommendedTip(reason),
    null when judged => words.trackerOfferJudgeTipBare,
    null => words.trackerOfferRecommendedTipBare,
  };
}

/// The questions of [list] that [change] takes away unanswered: the owner
/// closes the task or the epic, whose tasks on review close with it. None
/// for any other change.
int trackerQuestionsLapsing(TrackerList list, TrackerChange change) {
  if (change case TrackerSetStatus(
    :final number,
    status: TrackerStatus.done || TrackerStatus.dropped,
  )) {
    final item = list.items
        .where((item) => item.number == number && !item.isRelease)
        .firstOrNull;
    if (item == null) return 0;
    var asked = item.askedQuestions.length;
    if (item.isEpic) {
      for (final task in list.items) {
        if (task.epic == item.number &&
            !task.isEpic &&
            !task.isRelease &&
            task.status == TrackerStatus.review) {
          asked += task.askedQuestions.length;
        }
      }
    }
    return asked;
  }
  return 0;
}
