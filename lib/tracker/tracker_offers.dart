import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../app/helper_absence_said.dart';
import '../console/session_words.dart' show recommendedSign;
import '../core/ipc/helper_client.dart';
import '../core/model/helper_numbers.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_text.dart' show mdColumns;
import '../marks/marked_words.dart';
import '../panel/blocks/section_colours.dart' show SectionHue, sectionHueColour;
import '../shared/whole_commands.dart' show wholeCommands;
import 'tracker_book.dart';
import 'tracker_model.dart';
import 'tracker_row_parts.dart' show trackerTasksIn;

// The offers sessions make the owner (task 167): a finding beyond the task a
// session holds, which the owner decides with a press — a task for later, a
// fix in this task, or a drop. Until each offer of an item is decided, the
// item does not close: the window asks for the decisions first, and the
// helper refuses a close that comes without them (`tracker_offers_open`).

/// The decision the owner is recommended on an offer, and why, one line
/// (task 185). It decides nothing: the owner presses any.
final class TrackerOfferAdvice {
  const TrackerOfferAdvice(this.decision, {this.reason, this.judged = false});

  final TrackerOfferDecision decision;

  /// None when the session gave no reason.
  final String? reason;

  /// Whether a judge recommends it (task 266), as in every offer with a
  /// verdict; else the session itself, in an offer from before the verdicts.
  final bool judged;
}

/// An offer as its entry in the feed says it: a note whose first line is
/// `offer <N> by <session>: <title>`, then `into: <path>` when it is for
/// another project, `recommend: <decision>[: <reason>]` when the session
/// named one, `verdict: <what the judge found>`, a blank line and its
/// [text].
final class TrackerOffer {
  const TrackerOffer({
    required this.number,
    required this.by,
    required this.title,
    required this.text,
    this.project,
    this.advice,
    this.verdict,
  });

  /// Its number among the item's offers, counted from 1.
  final int number;

  /// The session that made it.
  final String by;
  final String title;
  final String text;

  /// The whole path of the project it is for, when another; none for the
  /// item's own.
  final String? project;

  /// The decision recommended to the owner; none when the session named
  /// none.
  final TrackerOfferAdvice? advice;

  /// What the judge found, one line (task 266); none in an offer from
  /// before the verdicts.
  final String? verdict;
}

/// The session's name runs to the first «: », as the helper reads it.
final _offerHead = RegExp(r'^offer ([0-9]+) by ((?:(?!: ).)+): (.+)$');

const _recommend = 'recommend: ';
const _verdict = 'verdict: ';

/// The offer note [text] makes; none for any other entry's words. A
/// `recommend:` or a `verdict:` line before the blank one leaves the text
/// whatever it says; a word the window does not know is no recommendation,
/// as the helper reads it.
TrackerOffer? trackerOfferOf(String text) {
  final lines = text.replaceAll('\r', '').split('\n');
  final head = _offerHead.firstMatch(lines.first.trimRight());
  final number = int.tryParse(head?[1] ?? '');
  if (head == null || number == null) return null;
  var at = 1;
  String? project;
  if (at < lines.length && lines[at].startsWith('into: ')) {
    final path = lines[at].substring('into: '.length).trim();
    if (path.isNotEmpty) project = path;
    at++;
  }
  TrackerOfferAdvice? advice;
  if (at < lines.length && lines[at].startsWith(_recommend)) {
    advice = _adviceOf(lines[at].substring(_recommend.length));
    at++;
  }
  String? verdict;
  if (at < lines.length && lines[at].startsWith(_verdict)) {
    final said = lines[at].substring(_verdict.length).trim();
    if (said.isNotEmpty) verdict = said;
    at++;
  }
  if (verdict != null && advice != null) {
    advice = TrackerOfferAdvice(
      advice.decision,
      reason: advice.reason,
      judged: true,
    );
  }
  return TrackerOffer(
    number: number,
    by: head[2]!,
    title: head[3]!.trim(),
    text: lines.skip(at).join('\n').trim(),
    project: project,
    advice: advice,
    verdict: verdict,
  );
}

/// The colour of what the judge says of an offer: its verdict and the star
/// of the decision it recommends. «текст судьи должен быть виден» (the
/// owner's task 266, 2026-12-12); lime since «слова судьи сделай лаймовым»,
/// «судья остаётся лаймовым» (task 337, 2026-12-14), yellow before.
Color trackerJudgeColour(Brightness brightness) =>
    sectionHueColour(SectionHue.lime, brightness);

/// The words [label] of a press under an offer, its star in the judge's
/// colour when [judged].
TextSpan trackerOfferPressSpan(
  String label, {
  required bool judged,
  required Brightness brightness,
}) => judged && label.startsWith(recommendedSign)
    ? TextSpan(
        children: [
          TextSpan(
            text: recommendedSign,
            style: TextStyle(color: trackerJudgeColour(brightness)),
          ),
          TextSpan(text: label.substring(recommendedSign.length)),
        ],
      )
    : TextSpan(text: label);

/// The recommendation of a `recommend:` line's [rest]: its decision, the
/// word before the first «: », and its reason, all after it, when not
/// empty.
TrackerOfferAdvice? _adviceOf(String rest) {
  final colon = rest.indexOf(': ');
  final word = (colon < 0 ? rest : rest.substring(0, colon)).trim();
  final reason = colon < 0 ? '' : rest.substring(colon + 2).trim();
  final decision = TrackerOfferDecision.values
      .where((decision) => decision.name == word)
      .firstOrNull;
  if (decision == null) return null;
  return TrackerOfferAdvice(decision, reason: reason.isEmpty ? null : reason);
}

/// The label of the press [decision] under an offer the session made with
/// [advice]: its words, after [recommendedSign] when the session recommends
/// it, as a way it recommends under its console wears it.
String trackerOfferPressLabel(
  AppLocalizations words,
  TrackerOfferDecision decision,
  TrackerOfferAdvice? advice,
) {
  final said = trackerOfferPressWords(words, decision);
  return advice?.decision == decision ? '$recommendedSign $said' : said;
}

/// How far apart the presses under an open offer stand, in cells.
const trackerOfferPressGap = 2;

/// The presses under an open offer the session made with [advice], [columns]
/// cells wide, each where it stands on the console's grid: in the order of
/// [TrackerOfferDecision.values], [trackerOfferPressGap] cells apart, a press
/// that would pass the right edge on the next line; and how many [lines]
/// they take. The page leaves its card that many blank lines, and the feed
/// puts each press at its cells over them: the row passed the edge of
/// a narrow feed, its last press out of reach (review of task 185, round 1,
/// finding 1).
({
  List<({TrackerOfferDecision decision, String label, int column, int line})>
  presses,
  int lines,
})
trackerOfferPresses(
  AppLocalizations words,
  TrackerOfferAdvice? advice,
  int columns,
) {
  final presses =
      <({TrackerOfferDecision decision, String label, int column, int line})>[];
  var column = 0;
  var line = 0;
  for (final decision in TrackerOfferDecision.values) {
    final label = trackerOfferPressLabel(words, decision, advice);
    final width = mdColumns(label);
    if (column > 0 && column + width > columns) {
      line++;
      column = 0;
    }
    presses.add((decision: decision, label: label, column: column, line: line));
    column += width + trackerOfferPressGap;
  }
  return (presses: presses, lines: line + 1);
}

/// The tip over the press [decision] that [advice] recommends: who does, the
/// judge or the session, and the reason when there is one; none for any
/// other press.
String? trackerOfferPressTip(
  AppLocalizations words,
  TrackerOfferDecision decision,
  TrackerOfferAdvice? advice,
) {
  if (advice == null || advice.decision != decision) return null;
  return switch (advice.reason) {
    final reason? when advice.judged => words.trackerOfferJudgeTip(reason),
    final reason? => words.trackerOfferRecommendedTip(reason),
    null when advice.judged => words.trackerOfferJudgeTipBare,
    null => words.trackerOfferRecommendedTipBare,
  };
}

/// [press] under the tip [tip], when there is one.
Widget trackerOfferTipped(String? tip, Widget press) =>
    tip == null ? press : Tooltip(message: tip, child: press);

/// The owner's decision on an offer as its note says it:
/// `offer <N> decided by the owner: <decision>`, the decision `task #<M>`,
/// `task #<M> in <path>`, `fix it here` or `dropped`.
typedef TrackerOfferDecided = ({
  int offer,
  TrackerOfferDecision decision,
  int? task,
  String? project,
});

final _offerDecided = RegExp(
  r'^offer ([0-9]+) decided by the owner: '
  r'(?:task #([0-9]+)(?: in (/.+))?|(fix it here)|(dropped))$',
);

/// The decision note [text] makes; none for any other entry's words.
TrackerOfferDecided? trackerOfferDecidedOf(String text) {
  final match = _offerDecided.firstMatch(text.trim());
  final offer = int.tryParse(match?[1] ?? '');
  if (match == null || offer == null) return null;
  if (match[2] case final task?) {
    return (
      offer: offer,
      decision: TrackerOfferDecision.task,
      task: int.tryParse(task),
      project: match[3],
    );
  }
  return (
    offer: offer,
    decision: match[4] != null
        ? TrackerOfferDecision.fix
        : TrackerOfferDecision.drop,
    task: null,
    project: null,
  );
}

/// The first note of a task made of an offer:
/// `added from offer <N> of #<M> by the owner`, and of an offer of another
/// project's task `added from offer <N> of #<M> in <path> by the owner`.
final _addedFromOffer = RegExp(
  r'^added from offer ([0-9]+) of #([0-9]+)(?: in (/.+))? by the owner$',
);

/// The offer and the item a task was made of, and the whole path of the
/// item's project when another, as its first note says it; none for any
/// other note.
({int offer, int task, String? project})? trackerAddedFromOfferOf(String text) {
  final match = _addedFromOffer.firstMatch(text.trim());
  final offer = int.tryParse(match?[1] ?? '');
  final task = int.tryParse(match?[2] ?? '');
  return offer == null || task == null
      ? null
      : (offer: offer, task: task, project: match?[3]);
}

/// The note the helper leaves a task it made of an offer in another
/// project when the decision then could not be written there:
/// `offer <N> of #<M> in <path> was not decided: <reason>` (task 167, P3-2
/// of the review).
final _offerNotDecided = RegExp(
  r'^offer ([0-9]+) of #([0-9]+) in (/.+?) was not decided: (.+)$',
  dotAll: true,
);

/// The offer, the item, the whole path of its project and the reason of a
/// decision that was not written, as that note says it; none for any other
/// note.
({int offer, int task, String project, String reason})?
trackerOfferNotDecidedOf(String text) {
  final match = _offerNotDecided.firstMatch(text.trim());
  final offer = int.tryParse(match?[1] ?? '');
  final task = int.tryParse(match?[2] ?? '');
  if (match == null || offer == null || task == null) return null;
  return (offer: offer, task: task, project: match[3]!, reason: match[4]!);
}

/// An offer of an item's feed with where it stands: [TrackerItem.offers]
/// says it, and an item from a helper that says none stands as its feed has
/// it, decided once a decision note names it. [decided] is that note.
typedef TrackerFeedOffer = ({
  TrackerOffer offer,
  TrackerOfferState state,
  TrackerOfferDecided? decided,
});

/// The owner's decisions on the offers of [task]'s feed, by offer, as its
/// decision notes say them.
Map<int, TrackerOfferDecided> trackerOfferDecisionsOf(TrackerTask task) {
  final decisions = <int, TrackerOfferDecided>{};
  for (final entry in task.entries) {
    if (entry.author != 'note') continue;
    final decided = trackerOfferDecidedOf(entry.text);
    if (decided != null) decisions[decided.offer] = decided;
  }
  return decisions;
}

/// The offers of [task]'s feed, in their order, and where each stands.
List<TrackerFeedOffer> trackerOffersOf(TrackerTask task) {
  final decisions = trackerOfferDecisionsOf(task);
  return [
    for (final entry in task.entries)
      if (entry.author == 'note')
        if (trackerOfferOf(entry.text) case final offer?)
          (
            offer: offer,
            state: trackerOfferStateOf(task.item, offer.number, decisions),
            decided: decisions[offer.number],
          ),
  ];
}

/// Where offer [number] of [item] stands: as [TrackerItem.offers] says it;
/// with none said, as the feed's [decisions] have it.
TrackerOfferState trackerOfferStateOf(
  TrackerItem item,
  int number,
  Map<int, TrackerOfferDecided> decisions,
) =>
    item.offerState(number) ??
    switch (decisions[number]?.decision) {
      TrackerOfferDecision.task => TrackerOfferState.task,
      TrackerOfferDecision.fix => TrackerOfferState.fix,
      TrackerOfferDecision.drop => TrackerOfferState.drop,
      null => TrackerOfferState.open,
    };

/// The items of [list] whose open offers [change] has to wait for, as the
/// helper refuses it otherwise (`tracker_offers_open`): the task closed as
/// done or dropped, or accepted on the last stage of its cycle, and an epic
/// closed with its tasks on review, which close with it. Empty for any
/// other change, and when none of them has an open offer.
List<TrackerItem> trackerOffersHolding(TrackerList list, TrackerChange change) {
  TrackerItem? numbered(int number) => list.items
      .where((item) => item.number == number && !item.isRelease)
      .firstOrNull;
  final List<TrackerItem> closing;
  switch (change) {
    case TrackerSetStatus(
      :final number,
      status: TrackerStatus.done || TrackerStatus.dropped,
    ):
      final item = numbered(number);
      if (item == null) return const [];
      closing = item.isEpic
          ? [
              item,
              for (final task in trackerTasksIn(list, item))
                if (task.status == TrackerStatus.review) task,
            ]
          : [item];
    case TrackerAcceptStage(:final number, :final stage):
      final item = numbered(number);
      if (item == null || item.isEpic) return const [];
      final cycle = list.workflow?.cycleOf(item);
      if (cycle == null || cycle.isEmpty || cycle.last.id != stage) {
        return const [];
      }
      closing = [item];
    default:
      return const [];
  }
  return [
    for (final item in closing)
      if (item.openOffers.isNotEmpty) item,
  ];
}

/// The words a refusal of the tracker is said by: in [words], what did not
/// come out and what to do (task 361), for every code a press of the owner's
/// gets ([trackerRefusals], [trackerRoutineRefusals]); the helper's own
/// English for a code only a session gets, or with no [words]. [answering],
/// the refusal is of an answer to a question.
String trackerRefusalSaid(
  AppLocalizations? words,
  Object error, {
  bool answering = false,
}) => switch (error) {
  // The frames of a comment's remarks, its tab gone as they were drawn.
  MarkRefusal.tooLarge when words != null => words.trackerImageTooLarge,
  MarkRefusal.pictures when words != null => words.trackerTooManyPictures(
    trackerMostPictures,
  ),
  MarkRefusal() when words != null => words.pictureUnwritten,
  HelperProtocolException(code: 'tracker_offers_open') when words != null =>
    words.trackerOffersOpenRefused,
  // An acceptance a question holds, and an answer come too late (task
  // 267).
  HelperProtocolException(code: 'tracker_question_open') when words != null =>
    words.trackerQuestionOpenRefused,
  HelperProtocolException(code: 'tracker_offer_decided')
      when words != null && answering =>
    words.trackerQuestionEndedRefused,
  // What a periodic task does not take (task 84).
  HelperProtocolException(:final code, :final message)
      when words != null && trackerRoutineRefusals.contains(code) =>
    words.trackerRoutineRefused(code, _apart(message)),
  // A field of a task's type (task 425).
  HelperProtocolException(code: 'tracker_bad_field') when words != null =>
    words.trackerRefusedBadField,
  HelperProtocolException(code: 'tracker_bad_field_value') when words != null =>
    words.trackerRefusedBadFieldValue,
  HelperProtocolException(code: 'tracker_field_changed') when words != null =>
    words.trackerRefusedFieldChanged,
  HelperProtocolException(code: 'tracker_write_failed', :final message)
      when words != null =>
    _writeRefused(words, message),
  HelperProtocolException(code: 'tracker_bad_wait', :final message)
      when words != null =>
    _waitRefused(words, message),
  HelperProtocolException(code: 'tracker_wait_cycle', :final message)
      when words != null =>
    switch (_refusedCircle.firstMatch(message)) {
      final m? => words.trackerWaitRefusedCircle(m[2]!, '#${m[1]}'),
      null => words.trackerRefused('tracker_wait_cycle'),
    },
  HelperProtocolException(code: 'tracker_too_many_comments')
      when words != null =>
    switch (trackerCommentsThatFit(error)) {
      final fits? && > 0 => words.trackerRefusedManyComments(fits),
      _ => words.trackerRefused('tracker_too_many_comments'),
    },
  // The comments on a session's changes, forgotten meanwhile (task 453).
  HelperProtocolException(code: 'session_changes_gone') when words != null =>
    words.sessionChangesGone,
  HelperProtocolException(:final code, :final message)
      when words != null && trackerRefusals.contains(code) =>
    switch (_refusalDetail(code, message)) {
      final detail? => words.trackerRefusedWith(
        _refusedWords(words, code),
        detail,
      ),
      null => _refusedWords(words, code),
    },
  // The home folder or the root of the disk shown as a project: the helper
  // gives it the code of a request it cannot read, and says so.
  HelperProtocolException(code: 'invalid_request', :final message)
      when words != null && message.startsWith(trackerNotAProject) =>
    words.trackerRefused('tracker_not_a_project'),
  // What any request of the window may get.
  HelperProtocolException(code: 'request_failed') when words != null =>
    words.failureRequestFailed,
  HelperProtocolException(code: 'incompatible_protocol') when words != null =>
    words.failureIncompatibleProtocol,
  HelperProtocolException(code: 'invalid_request') when words != null =>
    words.failureInvalidRequest,
  HelperProtocolException(
    code: 'runtime_unavailable' || 'runtime_stage_unavailable',
  )
      when words != null =>
    words.failureRuntimeUnavailable,
  HelperProtocolException(:final message) => message,
  HelperDisconnectedException(:final why) when words != null =>
    helperAbsenceSaid(words, why),
  // An answer this build cannot read.
  FormatException() ||
  TypeError() when words != null => words.trackerRefused('invalid_response'),
  TrackerSeveralRefusals(:final errors) =>
    errors.map((error) => trackerRefusalSaid(words, error)).join('\n'),
  TrackerImportRefused(:final error) when words != null =>
    words.trackerImportFailed(trackerRefusalReason(words, error)),
  TrackerImportRefused(:final error) => trackerRefusalSaid(null, error),
  _ => '$error',
};

/// How close runs of a routine may be, in minutes, as the helper's refusal of a
/// closer rule says it.
int _apart(String message) =>
    int.tryParse(
      RegExp(r'at least (\d+) minutes').firstMatch(message)?[1] ?? '',
    ) ??
    HelperNumber.routineIntervalMinutes.byDefault;

/// [trackerRefusalSaid] as it stands after «…: » in a sentence of the
/// window's; a text that is not the window's stays as it came.
String trackerRefusalReason(AppLocalizations words, Object error) {
  final said = trackerRefusalSaid(words, error);
  return said.isEmpty || said == trackerRefusalSaid(null, error)
      ? said
      : said[0].toLowerCase() + said.substring(1);
}

/// Several changes of one press refused, each for its own reason.
final class TrackerSeveralRefusals implements Exception {
  const TrackerSeveralRefusals(this.errors);

  final List<Object> errors;
}

/// The tasks of a file refused, all or a part of them, after the tracker
/// they go into was made (`startTracker`).
final class TrackerImportRefused implements Exception {
  const TrackerImportRefused(this.error);

  final Object error;
}

/// The window's sentence for the refusal [code]. On Linux git comes from the
/// system's packages, not from the Command Line Tools or Homebrew: that one
/// code has a sentence of its own there rather than a second copy of the
/// whole `trackerRefused` (task 421).
String _refusedWords(AppLocalizations words, String code) =>
    keysAreLinux && code == 'tracker_no_git'
    ? words.trackerNoGitLinux
    : words.trackerRefused(code);

/// What the helper's sentence [message] names that the owner needs to act:
/// the tasks a release still has, the releases a task is in, the place in
/// .saqlume something is in the way at, git's own words. None when it names
/// nothing so.
String? _refusalDetail(String code, String message) {
  switch (code) {
    case 'tracker_release_unfinished' ||
        'tracker_release_has_tasks' ||
        'tracker_release_ambiguous':
      final tasks = _refusedTasks.allMatches(message).map((m) => m[0]!);
      return tasks.isEmpty ? null : tasks.join(', ');
    case 'tracker_place_taken':
      return _refusedPlace.firstMatch(message)?[1];
    case 'tracker_git_failed':
      return _refusedByGit.firstMatch(message)?[1]!.trim();
    default:
      return null;
  }
}

final _refusedTasks = RegExp(r'#\d+');
final _refusedFits = RegExp(r': the first (\d+) fit\. ');

/// How many of the comments of a packet the helper refused for its size fit
/// in one (task 382); null for any other [error].
int? trackerCommentsThatFit(Object error) => switch (error) {
  HelperProtocolException(code: 'tracker_too_many_comments', :final message) =>
    int.tryParse(_refusedFits.firstMatch(message)?[1] ?? ''),
  _ => null,
};
final _refusedPlace = RegExp(r'^Something is already at (\.saqlume/.+), so ');
final _refusedByGit = RegExp(
  r"^git refused to change the tracker's history: (.+)$",
  dotAll: true,
);

/// Which of the tasks named cannot be waited on, and why, by the helper's
/// [message] (`TrackerRefusal.badWait`).
String _waitRefused(AppLocalizations words, String message) {
  final m = _refusedWait.firstMatch(message);
  return switch (m?[2]) {
    null => words.trackerRefused('tracker_bad_wait'),
    'a task does not wait on itself' => words.trackerWaitRefused(
      'itself',
      '#${m![1]}',
    ),
    final reason => words.trackerWaitRefused(
      reason.endsWith(' is closed')
          ? 'closed'
          : reason.startsWith('the tracker has no task ')
          ? 'missing'
          : 'other',
      _refusedTasks.firstMatch(reason)![0]!,
    ),
  };
}

final _refusedWait = RegExp(
  r'^Task (\d+) cannot wait on that: (a task does not wait on itself|'
  r'#\d+ is closed|the tracker has no task #\d+|'
  r'#\d+ is an epic, a release or a periodic task, not a task)\. ',
);
final _refusedCircle = RegExp(r'^Task (\d+) cannot wait on (#\d+): ');

/// What the helper could not write (`TrackerRefusal.writeFailed` and
/// `workflowWriteFailed`), by its [message]: a name that is taken, an
/// editor's save of the workflow file and a heading with a comment are no
/// trouble of the disk's.
String _writeRefused(AppLocalizations words, String message) {
  if (_refusedExists.firstMatch(message) case final m?) {
    return words.trackerRefusedExists(m[1]!);
  }
  if (_refusedKept.firstMatch(message) case final m?) {
    return words.trackerRefusedKept(m[1]!);
  }
  if (_refusedByHand.firstMatch(message) case final m?) {
    return words.trackerRefusedByHand(m[1]!);
  }
  if (_refusedComment.firstMatch(message) case final m?) {
    return words.trackerRefusedComment(m[1]!);
  }
  final said = words.trackerRefused('tracker_write_failed');
  final path = _refusedPath.firstMatch(message)?[1];
  return path == null ? said : words.trackerRefusedWith(said, path);
}

final _refusedExists = RegExp(r': (\S+) already exists\.$');
final _refusedKept = RegExp(r': the file saved \w+ is at (\S+): ');
final _refusedByHand = RegExp(r'; edit (\S+) by hand\.$');
final _refusedComment = RegExp(r' (\S+) holds a comment; .* by hand\.$');
final _refusedPath = RegExp(
  r': could not (?:create|read|write|delete|remove|move|copy a file to) '
  r'(?!the )(\S+?)[:.]?(?: to \S+| aside| .*)?$',
);

/// How the helper's refusal of a folder that is no project begins
/// (`TrackerRouteRefusal.notAProject`).
const trackerNotAProject = "A tracker is kept in a project's folder";

/// The codes of the helper's refusals a press of the owner's may get, which
/// the window says in its words (`trackerRefused`). With
/// [trackerRoutineRefusals] and the few [trackerRefusalSaid] says by
/// themselves these are `window` of `protocol/fixtures/tracker-refusals.json`,
/// which the helper's tests hold to its code; its `session` are the rest.
const trackerRefusals = {
  'tracker_missing',
  'tracker_exists',
  'tracker_no_such_item',
  'tracker_header_broken',
  'tracker_not_an_epic',
  'tracker_bad_status',
  'tracker_bad_type',
  'tracker_busy',
  'tracker_duplicate',
  'tracker_not_an_image',
  'tracker_image_too_large',
  'tracker_write_failed',
  'tracker_no_git',
  'tracker_entry_changed',
  'tracker_file_shown',
  'tracker_not_a_file',
  'tracker_file_too_large',
  'tracker_bad_file_name',
  'tracker_closed',
  'tracker_bad_wait',
  'tracker_wait_cycle',
  'tracker_archived',
  'tracker_epic_not_finished',
  'tracker_in_project_git',
  'tracker_archive_broken',
  'tracker_number_unknown',
  'tracker_place_taken',
  'tracker_git_failed',
  'tracker_snapshot_lost',
  'tracker_answer_too_large',
  'tracker_stage_stale',
  'tracker_no_such_stage',
  'tracker_not_a_project',
  'tracker_workflow_broken',
  'tracker_workflow_changed',
  'tracker_stage_notes_full',
  'tracker_bad_note',
  'tracker_releases_off',
  'tracker_release_ambiguous',
  'tracker_release_unfinished',
  'tracker_release_has_tasks',
  'tracker_offer_decided',
  'tracker_type_unknown',
  'tracker_no_type',
  'tracker_type_exists',
  'tracker_last_type',
  'tracker_type_in_use',
  'tracker_bad_type_name',
  'tracker_bad_icon',
  'tracker_not_routine',
  // The comments on the lines a task changed (task 382).
  'tracker_deferred',
  'tracker_line_comments_unread',
  'tracker_no_comment',
  'tracker_too_many_comments',
  'tracker_packet_kept',
  'owner_only',
  'invalid_response',
};

/// The codes of the helper's refusals of a periodic task's changes that
/// the window says in its words (`trackerRoutineRefused`).
const trackerRoutineRefusals = {
  'routine_rule_too_often',
  'routine_rule_unreadable',
  'routine_rule_unknown_day',
  'routine_rule_bad_month_day',
  'routine_rule_no_event',
  'routine_rule_unknown_event',
  'routine_rule_bad_moment',
  'routine_rule_no_zone',
  'routine_rule_unknown_zone',
  'routine_limit_out_of_range',
  'routine_no_command',
  'routine_no_agent',
  'routine_bad_value',
  'routine_shift_out_of_range',
  'tracker_routine_running',
  'tracker_routine_not_open',
  'tracker_routine_closed',
  'tracker_routine_not_running',
  'routine_bad_status',
  'routine_script_needs_command',
  'routine_script_too_long',
  // A pause of its run (task 152).
  'cannot_pause',
  // A session's edit the owner pressed (task 334).
  'tracker_routine_edit_stale',
  'tracker_routine_edit_needs_allow',
  // A routine of one run (task 393).
  'routine_rule_past',
  'routine_once_is_rule',
  'routine_once_needs_time',
  'routine_not_once',
  // A routine run by hand, and its command in a terminal (task 522).
  'routine_manual',
  'routine_place_needs_manual_command',
  'tracker_routine_needs_window',
  // A routine's key the owner wrote (task 426).
  'tracker_routine_bad_key',
  'tracker_routine_key_reserved',
  'tracker_routine_key_taken',
};

/// One open offer the dialog asks of: the item's number, the offer's, its
/// title and the decision its session recommends, none when the feed did
/// not read.
typedef TrackerOpenOffer = ({
  int item,
  int offer,
  String? title,
  TrackerOfferAdvice? advice,
});

/// What came of the open offers' dialog before a close
/// ([trackerDecideOffersFirst]).
enum TrackerOffersFirst {
  /// Each offer decided, none to be fixed here, or none open: the close
  /// goes.
  close,

  /// The owner chose «Fix it here» for one: the close does not go, and the
  /// task stays for its holder to fix it (codex's review of task 167,
  /// finding P2-2).
  fixing,

  /// The owner left the dialog with no fix chosen: nothing goes.
  left,
}

/// Before [change] goes to [project]'s tracker in [book]: when it closes an
/// item with offers open ([trackerOffersHolding]), lists them in a dialog,
/// each with the owner's decisions — no «Fix it here» for a task dropped —
/// and answers [TrackerOffersFirst.close] once each is decided,
/// [TrackerOffersFirst.fixing] once a fix went, however the dialog ended,
/// and [TrackerOffersFirst.left] when the owner leaves without one. Close at
/// once for a change no open offer holds. A task «A task for later» made is
/// opened with [openMade] once the dialog is gone, its project named when it is
/// another one than [project]'s, as a press under the offer in the feed
/// opens it (codex review of task 167, round 2, P2-6).
Future<TrackerOffersFirst> trackerDecideOffersFirst(
  BuildContext context, {
  required TrackerBook book,
  required String project,
  required TrackerChange change,
  void Function(int task, String? project)? openMade,
}) async {
  final list = book.list(project);
  if (list == null) return TrackerOffersFirst.close;
  final holding = trackerOffersHolding(list, change);
  if (holding.isEmpty) return TrackerOffersFirst.close;
  return _decideOffersOf(
    context,
    book: book,
    project: project,
    holding: holding,
    dropping:
        change is TrackerSetStatus && change.status == TrackerStatus.dropped,
    closing: true,
    openMade: openMade,
  );
}

/// The open offers of [item] in [project]'s tracker in [book], decided in
/// the dialog of a close with no close after it: its offers pill pressed
/// where its feed has no note of one to go to (codex review of task 167,
/// round 3, P3-2). A task made is opened with [openMade].
Future<void> trackerDecideOffersOf(
  BuildContext context, {
  required TrackerBook book,
  required String project,
  required TrackerItem item,
  void Function(int task, String? project)? openMade,
}) async {
  if (item.openOffers.isEmpty) return;
  await _decideOffersOf(
    context,
    book: book,
    project: project,
    holding: [item],
    dropping: false,
    closing: false,
    openMade: openMade,
  );
}

Future<TrackerOffersFirst> _decideOffersOf(
  BuildContext context, {
  required TrackerBook book,
  required String project,
  required List<TrackerItem> holding,
  required bool dropping,
  required bool closing,
  void Function(int task, String? project)? openMade,
}) async {
  final words = AppLocalizations.of(context);
  final open = <TrackerOpenOffer>[];
  for (final item in holding) {
    // Their titles and recommendations are in the item's feed; one that
    // does not read says the offers by their numbers.
    final notes = <int, TrackerOffer>{};
    try {
      final task = await book.task(project, item.ref);
      for (final offer in trackerOffersOf(task)) {
        notes[offer.offer.number] = offer.offer;
      }
    } on Object {
      // The numbers alone.
    }
    for (final offer in item.openOffers) {
      open.add((
        item: item.number,
        offer: offer,
        title: notes[offer]?.title,
        advice: notes[offer]?.advice,
      ));
    }
  }
  if (!context.mounted) return TrackerOffersFirst.left;
  // A fix that went keeps the task, whether the owner then decides the
  // rest or leaves.
  var fixing = false;
  final made = <({int task, String? project})>[];
  final decided = await showAppDialog<bool>(
    dialog: ActOf.openOffers,
    context: context,
    builder: (context) => _OffersDialog(
      offers: open,
      dropping: dropping,
      closing: closing,
      decide: (offer, decision) async {
        try {
          final answer = await book.decideOffer(
            project,
            TrackerDecideOffer(
              number: offer.item,
              offer: offer.offer,
              decision: decision,
            ),
            words: words,
          );
          if (answer case (task: final task?, :final project)) {
            made.add((task: task, project: project));
          }
        } on Object catch (error) {
          return trackerRefusalSaid(words, error);
        }
        if (decision == TrackerOfferDecision.fix) fixing = true;
        return null;
      },
    ),
  );
  if (openMade != null) {
    for (final task in made) {
      openMade(task.task, task.project);
    }
  }
  if (fixing) return TrackerOffersFirst.fixing;
  return decided == true ? TrackerOffersFirst.close : TrackerOffersFirst.left;
}

class _OffersDialog extends StatefulWidget {
  const _OffersDialog({
    required this.offers,
    required this.dropping,
    required this.closing,
    required this.decide,
  });

  final List<TrackerOpenOffer> offers;
  final bool dropping;

  /// Asked before a close, which goes once each is decided; else the
  /// offers alone, their notes gone from the feed.
  final bool closing;

  /// Sends the decision; answers the refusal, or null once it went.
  final Future<String?> Function(
    TrackerOpenOffer offer,
    TrackerOfferDecision decision,
  )
  decide;

  @override
  State<_OffersDialog> createState() => _OffersDialogState();
}

class _OffersDialogState extends State<_OffersDialog> {
  /// The decisions that went, and the one on its way, by offer.
  final _decided = <TrackerOpenOffer, TrackerOfferDecision>{};
  TrackerOpenOffer? _sending;
  String? _refused;

  Future<void> _decide(
    TrackerOpenOffer offer,
    TrackerOfferDecision decision,
  ) async {
    if (_sending != null) return;
    // Shown decided at once; a refusal takes it back.
    setState(() {
      _sending = offer;
      _decided[offer] = decision;
      _refused = null;
    });
    final refused = await widget.decide(offer, decision);
    if (!mounted) return;
    setState(() {
      _sending = null;
      if (refused != null) {
        _decided.remove(offer);
        _refused = refused;
      }
    });
    if (refused == null && _decided.length == widget.offers.length) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final refused = _refused;
    final several = widget.offers.map((offer) => offer.item).toSet().length > 1;
    return AppDialog(
      key: const ValueKey('tracker-offers-dialog'),
      title: widget.closing
          ? words.trackerOffersFirstTitle
          : words.trackerOffersTitle,
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.stopCancel),
        ),
      ],
      children: [
        Text(
          widget.closing
              ? words.trackerOffersFirstBody
              : words.trackerOffersNoNoteBody,
        ),
        for (final offer in widget.offers) ...[
          const SizedBox(height: 10),
          Text(
            // A command in it whole where it wraps (the owner's task 257).
            wholeCommands(
              [
                if (several) '#${offer.item}',
                words.trackerOfferNumber(offer.offer),
                ?offer.title,
              ].join(' · '),
            ),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 4),
          switch (_decided[offer]) {
            final decision? => Text(
              trackerOfferDecisionWords(words, decision),
              key: ValueKey(
                'tracker-offer-dialog-${offer.item}-${offer.offer}-decided',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            null => Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final decision in TrackerOfferDecision.values)
                  if (!widget.dropping || decision != TrackerOfferDecision.fix)
                    trackerOfferTipped(
                      trackerOfferPressTip(words, decision, offer.advice),
                      _button(
                        theme,
                        ValueKey(
                          'tracker-offer-dialog-${offer.item}-${offer.offer}-'
                          '${decision.name}',
                        ),
                        trackerOfferPressSpan(
                          trackerOfferPressLabel(words, decision, offer.advice),
                          judged: offer.advice?.judged ?? false,
                          brightness: theme.brightness,
                        ),
                        _sending == null
                            ? () => _decide(offer, decision)
                            : null,
                      ),
                    ),
              ],
            ),
          },
        ],
        if (refused != null) ...[
          const SizedBox(height: 8),
          Text(
            refused,
            key: const ValueKey('tracker-offers-refused'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ],
      ],
    );
  }

  /// A small outlined button, as the card's stage buttons are.
  static Widget _button(
    ThemeData theme,
    Key key,
    TextSpan label,
    VoidCallback? onPressed,
  ) => TextButton(
    key: key,
    style: TextButton.styleFrom(
      minimumSize: Size.zero,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      side: BorderSide(color: theme.colorScheme.outlineVariant),
    ),
    onPressed: onPressed,
    child: Text.rich(label, style: theme.textTheme.bodySmall),
  );
}

/// The words of the owner's press [decision] on an open offer: «Make a
/// task», «Fix it here», «Drop».
String trackerOfferPressWords(
  AppLocalizations words,
  TrackerOfferDecision decision,
) => switch (decision) {
  TrackerOfferDecision.task => words.trackerOfferMakeTask,
  TrackerOfferDecision.fix => words.trackerOfferFixHere,
  TrackerOfferDecision.drop => words.trackerOfferDrop,
};

/// What [decision] says once it is made, with no task's number.
String trackerOfferDecisionWords(
  AppLocalizations words,
  TrackerOfferDecision decision,
) => switch (decision) {
  TrackerOfferDecision.task => words.trackerOfferDecidedTaskMade,
  TrackerOfferDecision.fix => words.trackerOfferDecidedFix,
  TrackerOfferDecision.drop => words.trackerOfferDecidedDrop,
};
