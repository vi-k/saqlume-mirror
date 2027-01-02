/// The window's view of a project's task tracker, as the helper's
/// `tracker_list`, `tracker_task`, `tracker_archive` and
/// `tracker_archived_task` routes answer it, and the changes the
/// window sends back through `tracker_change`.
library;

import '../changes/line_comments.dart';
import '../changes/line_place.dart';
import '../core/model/load_pause.dart';
import '../core/model/routine_task.dart';
import '../panel/blocks/section_colours.dart' show SectionHue, sectionHueNamed;
import 'routine_key.dart';
import 'tracker_fields.dart';
import 'tracker_review_run.dart';
import 'tracker_stage_visits.dart';

export '../core/model/routine_task.dart';
export 'tracker_fields.dart';
export 'tracker_review_run.dart';
export 'tracker_stage_visits.dart';

/// What a tracker's tab, page, link or draft names (task 426): a task,
/// epic or release by its number, or a routine by its key.
sealed class TrackerRef {
  const TrackerRef();

  /// [text] as a tab writes it after its project: `#N` or `@key`; null for
  /// anything else.
  static TrackerRef? tryParse(String text) {
    if (text.startsWith('#')) {
      final digits = text.substring(1);
      final number = int.tryParse(digits);
      if (number == null || number < 0 || '$number' != digits) return null;
      return TrackerNumber(number);
    }
    if (text.startsWith('@')) {
      final key = text.substring(1);
      return routineKeyProblem(key) == null ? TrackerRoutineKey(key) : null;
    }
    return null;
  }

  /// How a tab writes it after its project: `#N` or `@key`.
  String get written;

  /// Its number, null for a routine's key.
  int? get number;

  /// Its key, null for a number.
  String? get key;
}

/// A task, epic or release of the tracker by its number.
final class TrackerNumber extends TrackerRef {
  const TrackerNumber(this.value);

  final int value;

  @override
  String get written => '#$value';

  @override
  int get number => value;

  @override
  String? get key => null;

  @override
  bool operator ==(Object other) =>
      other is TrackerNumber && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => written;
}

/// A routine of the tracker by its key (task 426).
final class TrackerRoutineKey extends TrackerRef {
  const TrackerRoutineKey(this.value);

  final String value;

  @override
  String get written => '@$value';

  @override
  int? get number => null;

  @override
  String get key => value;

  @override
  bool operator ==(Object other) =>
      other is TrackerRoutineKey && other.value == value;

  @override
  int get hashCode => Object.hash(TrackerRoutineKey, value);

  @override
  String toString() => written;
}

/// [ref] as a request of the helper names it: `number`, or a routine's
/// `routine` (task 426).
Map<String, Object> trackerRefPayload(TrackerRef ref) => switch (ref) {
  TrackerNumber(:final value) => {'number': value},
  TrackerRoutineKey(:final value) => {'routine': value},
};

/// The path a tab of the window's centre opens [ref] of [project] under,
/// among the files beside a console: `tracker:<project>#N` or
/// `tracker:<project>@<key>`.
String trackerTabPath(String project, TrackerRef ref) =>
    'tracker:$project${ref.written}';

/// What a tab's [path] names ([trackerTabPath]), or null for a file. Read
/// from the end: neither a number nor a key holds `#` or `@`, so a project
/// path holding them is read whole.
({String project, TrackerRef ref})? trackerTabOf(String path) {
  if (!path.startsWith('tracker:')) return null;
  final at = path.lastIndexOf('#') > path.lastIndexOf('@')
      ? path.lastIndexOf('#')
      : path.lastIndexOf('@');
  if (at < 'tracker:'.length) return null;
  final ref = TrackerRef.tryParse(path.substring(at));
  final project = path.substring('tracker:'.length, at);
  if (ref == null || project.isEmpty) return null;
  return (project: project, ref: ref);
}

const _newTab = 'tracker-new:';

/// The path of the tab where a new item of [project] is written before it
/// is made: draft [id], a task among those out of any epic, a task of
/// [epic], an epic ([isEpic]), or a routine of the kind [routine] says, that
/// of the block whose + opened it (tasks 323 and 522): a periodic one's path
/// is the one all routines had.
String trackerNewTabPath(
  String project,
  String id, {
  int? epic,
  bool isEpic = false,
  RoutineKind? routine,
}) {
  assert(id.isNotEmpty && !id.contains('#') && !id.contains('@'), id);
  assert(epic == null || !isEpic, 'an epic belongs to no epic');
  assert(routine == null || (epic == null && !isEpic), 'a routine is alone');
  final under = isEpic
      ? '@epic'
      : switch (routine) {
          RoutineKind.manual => '@routine-manual',
          RoutineKind.once => '@routine-once',
          RoutineKind.event => '@routine-event',
          RoutineKind.periodic => '@routine',
          null => epic == null ? '' : '@$epic',
        };
  return '$_newTab$project#$id$under';
}

/// The new item a tab's [path] is written in ([trackerNewTabPath]), or
/// null for any other tab.
({String project, String id, int? epic, bool isEpic, RoutineKind? routine})?
trackerNewTabOf(String path) {
  if (!path.startsWith(_newTab)) return null;
  final hash = path.lastIndexOf('#');
  if (hash < _newTab.length) return null;
  final project = path.substring(_newTab.length, hash);
  final rest = path.substring(hash + 1);
  final at = rest.indexOf('@');
  final id = at < 0 ? rest : rest.substring(0, at);
  if (project.isEmpty || id.isEmpty) return null;
  if (at < 0) {
    return (project: project, id: id, epic: null, isEpic: false, routine: null);
  }
  final under = rest.substring(at + 1);
  final routine = switch (under) {
    'routine-manual' => RoutineKind.manual,
    'routine-once' => RoutineKind.once,
    'routine-event' => RoutineKind.event,
    // `@periodic`: a routine's tab of a build before task 393, its draft
    // kept under that path.
    'routine' || 'periodic' => RoutineKind.periodic,
    _ => null,
  };
  if (under == 'epic' || routine != null) {
    return (
      project: project,
      id: id,
      epic: null,
      isEpic: under == 'epic',
      routine: routine,
    );
  }
  final epic = int.tryParse(under);
  if (epic == null || epic < 0 || '$epic' != under) return null;
  return (project: project, id: id, epic: epic, isEpic: false, routine: null);
}

const _changesTab = 'tracker-changes:';

/// The path of the tab of what task [number] of [project] changed (task
/// 452).
String trackerChangesTabPath(String project, int number) =>
    '$_changesTab$project#$number';

/// The task whose changes a tab's [path] shows ([trackerChangesTabPath]),
/// or null for any other tab.
({String project, int number})? trackerChangesTabOf(String path) {
  if (!path.startsWith(_changesTab)) return null;
  final hash = path.lastIndexOf('#');
  if (hash <= _changesTab.length) return null;
  final number = int.tryParse(path.substring(hash + 1));
  if (number == null || number < 1) return null;
  return (project: path.substring(_changesTab.length, hash), number: number);
}

const _sessionChangesTab = 'session-changes:';

/// The path of the tab of what a session changed (task 453): [key] is its
/// `AgentSession.changesKey`.
String sessionChangesTabPath(String key) => '$_sessionChangesTab$key';

/// The session whose changes a tab's [path] shows ([sessionChangesTabPath]),
/// or null for any other tab.
String? sessionChangesTabOf(String path) =>
    path.startsWith(_sessionChangesTab) &&
        path.length > _sessionChangesTab.length
    ? path.substring(_sessionChangesTab.length)
    : null;

/// Whether a tab's [path] shows changes, a task's or a session's.
bool isChangesTab(String path) =>
    trackerChangesTabOf(path) != null || sessionChangesTabOf(path) != null;

/// Whether a tab's [path] is the window's own — a task's, a new item's or
/// the changes of a task or a session — rather than a file's. The archive's and the deferred tasks' tabs gave
/// way to the tracker block (task 82).
bool isTrackerTab(String path) =>
    trackerTabOf(path) != null ||
    trackerNewTabOf(path) != null ||
    isChangesTab(path);

/// `![](img-1.png)`: a picture of a feed entry, by its name in the item's
/// folder.
final trackerPictureLink = RegExp(r'!\[[^\]]*\]\(([^)\s/]+)\)');

/// The kinds of file a feed shows as a picture, by their extension. A comment
/// sends them as pictures, so the helper's `TrackerScan.imageExtensions`
/// holds each of them; another file goes as a file.
const trackerPictureKinds = {'png', 'jpg', 'jpeg', 'gif', 'webp'};

/// Whether the file at [path] is of a kind a feed shows as a picture
/// ([trackerPictureKinds]), by its extension in any case.
bool trackerIsPicture(String path) {
  final dot = path.lastIndexOf('.');
  return dot >= 0 &&
      trackerPictureKinds.contains(path.substring(dot + 1).toLowerCase());
}

/// The state of a task. Only the window (the owner) sets it. A [deferred]
/// task is an open one put off: no session takes it, and no count but its
/// own counts it (task 76).
enum TrackerStatus {
  open,
  working,
  review,
  returned,
  done,
  dropped,
  deferred,

  /// Waits on other tasks of the tracker ([TrackerItem.waits]): nobody
  /// holds it, it opens again by itself once they close (task 135).
  waiting;

  /// The status the helper named, or null for one this build does not know.
  static TrackerStatus? fromWire(String name) {
    for (final status in values) {
      if (status.name == name) return status;
    }
    return null;
  }
}

/// The key of a task's type (task 76): the three standard ones, a feature,
/// a bug and tech debt, or one of a project's own, whose file is
/// `.saqlume/tracker/types/<key>.md` (task 424). A task may have none.
///
/// A string, as the helper's `TrackerTypeKey` is: two keys are one type
/// when their words are, and a set or a map of them needs nothing more.
/// Made by [fromWire] alone, which holds a key to its shape.
extension type const TrackerTypeKey._(String key) {
  static const feature = TrackerTypeKey._('feature');
  static const bug = TrackerTypeKey._('bug');
  static const debt = TrackerTypeKey._('debt');

  /// The standard types, in the order a project with no list of its own
  /// has them.
  static const standard = [feature, bug, debt];

  /// The type the helper or a file named; null for none, or for a word of
  /// no key's shape (`^[a-z0-9][a-z0-9-]{0,39}$`, the helper's), and for
  /// `none`, which no type may be called: the layout keeps the tasks of no
  /// type by it.
  static TrackerTypeKey? fromWire(Object? name) =>
      name is String && name != 'none' && _stageKeyShape.hasMatch(name)
      ? TrackerTypeKey._(name)
      : null;
}

/// The type a new task of [list]'s project is given when the owner chose
/// none ([TrackerWorkflowRef.defaultType]): a feature till the list is read,
/// or from a helper that says no workflow.
TrackerTypeKey? trackerDefaultType(TrackerList? list) =>
    switch (list?.workflow) {
      final workflow? => workflow.defaultType,
      null => TrackerTypeKey.feature,
    };

/// The types the window offers a task of [workflow]'s project, in its
/// order: in «Type ▾», the filter's signs and its funnel, a press on a
/// task's sign and the measures of the tracker. The project's list's
/// ([TrackerWorkflowRef.offered]), none when no type of it applies; the
/// standard ones till the list is read, or from a helper that says no
/// workflow.
List<TrackerTypeKey> trackerTypeChoices(TrackerWorkflowRef? workflow) =>
    workflow?.offered ?? TrackerTypeKey.standard;

/// How a session works on an epic: [interactive] waits for the owner's word
/// on its plan, [auto] works on its own. Absent or unknown on the wire reads
/// as [interactive].
enum TrackerMode {
  interactive,
  auto;

  static TrackerMode fromWire(Object? name) {
    for (final mode in values) {
      if (mode.name == name) return mode;
    }
    return interactive;
  }
}

/// Whether the tracker can keep its history: every change is a commit in a
/// git of the tracker's own, which needs git on the Mac ([missing] when
/// there is none) and a `.saqlume` folder the project's git does not track
/// ([inProjectGit]). Absent or unknown on the wire reads as [ok].
enum TrackerGitState {
  ok,
  missing,
  inProjectGit;

  static TrackerGitState fromWire(Object? name) => switch (name) {
    'missing' => missing,
    'in_project_git' => inProjectGit,
    _ => ok,
  };
}

/// The cycles a workflow has: the stages a task, an epic and a release go
/// by.
enum TrackerCycleKind { task, epic, release }

/// Where an offer to the owner stands (task 167): [open] waits for the
/// owner's press; the rest say how they decided it, a task made of it
/// ([task]), fixed in the task it was found in ([fix]) or dropped ([drop]).
enum TrackerOfferState {
  open,
  task,
  fix,
  drop,

  /// A question the owner has to answer: it keeps the item on its stage.
  ask,

  /// A question the owner may leave: the next acceptance takes it away.
  may,

  /// A session's proposal of a new title (task 669): it keeps nothing, and
  /// no acceptance of a stage takes it away.
  title,
  answered,
  withdrawn,

  /// A question nobody answered and nobody asks any more; an edit of a
  /// periodic task closed while it waited (task 334).
  lapsed,

  /// A session's edit of a periodic task waiting for the owner (task 334).
  edit,

  /// An edit the owner accepted: the task is as it proposes.
  accepted,

  /// An edit the owner rejected, or whose entry they deleted.
  rejected,

  /// An edit its session's later one took the place of.
  replaced;

  /// Whether it is of a session's question (task 267), not of a finding
  /// or an edit.
  bool get isQuestion => switch (this) {
    open || task || fix || drop => false,
    ask || may || title || answered || withdrawn || lapsed => true,
    edit || accepted || rejected || replaced => false,
  };

  /// Whether it is of a session's edit of a periodic task (task 334); a
  /// [lapsed] one is either's.
  bool get isEdit => switch (this) {
    edit || accepted || rejected || replaced || lapsed => true,
    _ => false,
  };

  /// Whether it still waits for the owner.
  bool get waits => switch (this) {
    open || ask || may || title || edit => true,
    _ => false,
  };

  /// The state the helper named; one this build does not know reads as
  /// [open], as the helper's file reads it: an offer is not lost.
  static TrackerOfferState fromWire(Object? name) {
    for (final state in values) {
      if (state.name == name) return state;
    }
    return open;
  }
}

/// A session's edit of a periodic task (task 334): what the owner decides.
enum TrackerEditDecision {
  accept,
  reject;

  /// None for a word this build does not know.
  static TrackerEditDecision? fromWire(Object? name) =>
      values.where((decision) => decision.name == name).firstOrNull;
}

/// What the helper says of an edit beyond its note (`edits` of the task's
/// answer): whether the task changed since, the script it proposes and the
/// print Allow sends back.
final class TrackerEditFacts {
  const TrackerEditFacts({
    required this.number,
    required this.state,
    this.stale = false,
    this.script,
    this.scriptPrint,
    this.scriptAfter,
    this.scriptWas,
  });

  /// None for an entry this build cannot read.
  static TrackerEditFacts? tryFromJson(Object? json) {
    if (json case {'number': final num number, 'state': final String state}) {
      return TrackerEditFacts(
        number: number.toInt(),
        state: TrackerOfferState.fromWire(state),
        stale: json['stale'] == true,
        script: json['script'] as String?,
        scriptPrint: json['script_print'] as String?,
        scriptAfter: json['script_after'] as String?,
        scriptWas: json['script_was'] as String?,
      );
    }
    return null;
  }

  final int number;
  final TrackerOfferState state;

  /// The task changed after it was written: it can only be rejected.
  final bool stale;

  /// The script it proposes, as its file holds it.
  final String? script;

  /// For one of the runner, the command or the script waiting: the print
  /// of the script in the folder once it is accepted, which Allow sends
  /// back. The window counts no print itself.
  final String? scriptPrint;

  /// The text of that script, which Allow shows: the edit's own or the
  /// folder's `run.sh`, a file left by an agent's task too (codex review of
  /// task 334, round 1, finding 1). None for no script.
  final String? scriptAfter;

  /// The folder's `run.sh` as it is, which Allow marks the change against:
  /// an agent's task keeps one its tab is not given (codex review of task
  /// 334, round 2, finding 2). Empty for none.
  final String? scriptWas;
}

/// One offer of an item, by its number among the item's offers, counted
/// from 1, and where it stands (task 167).
typedef TrackerOfferMark = ({int number, TrackerOfferState state});

/// The owner's decision on an offer (task 167), as `decide_offer` names
/// it: a deferred task made of it, fixed in the task it was found in, or
/// dropped.
enum TrackerOfferDecision { task, fix, drop }

/// Why a task stopped at a stage's limit (task 72): its rounds ran out
/// (a round was refused), its time ran out (the session goes on with what
/// runs), or the session called the owner itself.
enum TrackerOverReason {
  rounds,
  time,
  stuck;

  /// Null for a word the helper does not send.
  static TrackerOverReason? fromWire(Object? value) =>
      values.where((reason) => reason.name == value).firstOrNull;
}

/// A task's counts on the stage with limits it stands on or stopped at
/// (task 72), as the helper's row carries them: the round it is in, the
/// seconds of work its header holds (up to ten minutes behind the clock),
/// what the owner added, and why it stopped, when it did. The stage's own
/// limits are its workflow's ([TrackerStageMark.rounds],
/// [TrackerStageMark.limit]).
final class TrackerItemLimits {
  const TrackerItemLimits({
    required this.stage,
    this.round = 0,
    this.worked = Duration.zero,
    this.extraRounds = 0,
    this.extraTime = Duration.zero,
    this.over,
  });

  /// None for no counts, and from a helper from before them.
  static TrackerItemLimits? fromJson(Object? json) {
    if (json case {'stage': final String stage} when stage.isNotEmpty) {
      int number(String key) => switch (json[key]) {
        final num value => value.toInt(),
        _ => 0,
      };
      return TrackerItemLimits(
        stage: stage,
        round: number('round'),
        worked: Duration(seconds: number('worked')),
        extraRounds: number('extra_rounds'),
        extraTime: Duration(seconds: number('extra_seconds')),
        over: TrackerOverReason.fromWire(json['over']),
      );
    }
    return null;
  }

  final String stage;
  final int round;
  final Duration worked;
  final int extraRounds;
  final Duration extraTime;
  final TrackerOverReason? over;
}

/// The releases after the first of a task's [json] (`also_in`, task 420),
/// each once and none but positive numbers; none from a helper from before.
List<int> _alsoIn(Map<String, Object?> json) => <int>{
  for (final value in (json['also_in'] as List<Object?>? ?? const []))
    if (value case final num number when number > 0) number.toInt(),
}.toList();

/// One task, epic or release of a tracker.
final class TrackerItem {
  const TrackerItem({
    required this.number,
    required this.folder,
    required this.isEpic,
    required this.epic,
    required this.title,
    required this.status,
    required this.order,
    required this.created,
    required this.closed,
    required this.entries,
    required this.images,
    required this.headerBroken,
    required this.duplicate,
    this.session,
    this.sessionProcess,
    this.mode = TrackerMode.interactive,
    this.tags = const [],
    this.type,
    this.stage,
    this.entered = const [],
    this.skipped = const [],
    this.accepted,
    this.heard,
    this.heardProcess,
    this.advice,
    this.adviceReason,
    this.openComments = 0,
    this.atGate,
    this.marked = false,
    this.waitSince,
    this.resumedWait,
    this.isRelease = false,
    this.isRoutine = false,
    this.routine,
    this.archivedKind = RoutineKind.periodic,
    this.routineOrigin,
    this.routineKey,
    this.reviewRun,
    this.release,
    this.alsoIn = const [],
    this.next = false,
    this.foundIn,
    this.waits = const [],
    this.woke,
    this.offers = const [],
    this.stamp = '',
    this.limits,
    this.heldBy,
    this.heldBefore = const [],
    this.closeOrder,
    this.fields = const {},
    this.sessionName,
  });

  factory TrackerItem.fromJson(Map<String, Object?> json) => TrackerItem(
    number: json['number']! as int,
    folder: json['folder']! as String,
    isEpic: json['is_epic'] as bool? ?? false,
    epic: json['epic'] as int?,
    title: json['title'] as String? ?? '',
    status: switch (json['status']) {
      final String name => TrackerStatus.fromWire(name),
      _ => null,
    },
    order: json['order'] as int? ?? 0,
    created: json['created'] as String?,
    closed: json['closed'] as String?,
    entries: json['entries'] as int? ?? 0,
    images: json['images'] as int? ?? 0,
    headerBroken: json['header_broken'] as bool? ?? false,
    duplicate: json['duplicate'] as bool? ?? false,
    session: json['session'] as String?,
    sessionProcess: TrackerProcess.fromJson(json['session_process']),
    mode: TrackerMode.fromWire(json['mode']),
    tags: List.unmodifiable([
      for (final tag in (json['tags'] as List<Object?>? ?? const []))
        if (tag is String) tag,
    ]),
    type: TrackerTypeKey.fromWire(json['type']),
    stage: json['stage'] as String?,
    entered: _keys(json['entered']),
    skipped: _keys(json['skipped']),
    // None from a helper from before it sends one: no acceptance.
    accepted: json['accepted'] as String?,
    // None from a helper from before it: the holder is taken to have heard.
    heard: json['heard'] as String?,
    heardProcess: TrackerProcess.fromJson(json['heard_process']),
    // None from a helper from before task 267's advice: nothing starred.
    advice: TrackerStageAdvice.fromWire(json['advice']),
    adviceReason: json['advice_reason'] as String?,
    openComments: (json['open_comments'] as num?)?.toInt() ?? 0,
    atGate: json['at_gate'] as String?,
    marked: json['marked'] == true,
    waitSince: (json['wait_since'] as num?)?.toInt(),
    // None from a helper from before it: no acceptance after Continue.
    resumedWait: (json['resumed_wait'] as num?)?.toInt(),
    isRelease: json['is_release'] as bool? ?? false,
    // None from a helper from before task 84.
    isRoutine: json['is_routine'] as bool? ?? false,
    routine: TrackerRoutine.tryFromJson(json['routine']),
    routineOrigin: switch (json['routine_origin']) {
      final String key when routineKeyProblem(key) == null => key,
      _ => null,
    },
    // A routine's key (task 426): it has no number of its own.
    routineKey: switch (json['key']) {
      final String key when routineKeyProblem(key) == null => key,
      _ => null,
    },
    // None from a helper from before task 390.
    reviewRun: TrackerReviewRun.tryFromJson(json['review_run']),
    release: (json['release'] as num?)?.toInt(),
    alsoIn: _alsoIn(json),
    next: json['next'] as bool? ?? false,
    foundIn: (json['found_in'] as num?)?.toInt(),
    waits: [
      for (final number in (json['waits'] as List<Object?>? ?? const []))
        if (number case final num value) value.toInt(),
    ],
    woke: json['woke'] as String?,
    // None when it has none, and from a helper from before them (task 167).
    offers: List.unmodifiable(<TrackerOfferMark>[
      for (final offer in (json['offers'] as List<Object?>? ?? const []))
        if (offer case {'number': final num number, 'state': final state})
          (number: number.toInt(), state: TrackerOfferState.fromWire(state))
        else if (offer case {'number': final num number})
          (number: number.toInt(), state: TrackerOfferState.open),
    ]),
    // None from a helper from before it: the tab reads its task again on
    // every revision, as it did then.
    stamp: json['stamp'] as String? ?? '',
    limits: TrackerItemLimits.fromJson(json['limits']),
    // None from a helper from before task 182.
    heldBy: json['held_by'] as String?,
    heldBefore: _keys(json['held_before']),
    closeOrder: (json['close_order'] as num?)?.toInt(),
    // None from a helper from before task 425, and for an item of none.
    fields: trackerFieldValues(json['fields']),
    sessionName: json['session_name'] as String?,
  );

  /// The stage keys of a list the helper wrote, none when it wrote none.
  static List<String> _keys(Object? value) => List.unmodifiable([
    for (final key in (value as List<Object?>? ?? const []))
      if (key is String) key,
  ]);

  final int number;

  /// Relative to `.saqlume/tracker/`: `14-name` or `3-epic/14-name`.
  final String folder;
  final bool isEpic;

  /// The number of the epic a task belongs to.
  final int? epic;
  final String title;

  /// Null for an epic, or for a status this build does not know.
  final TrackerStatus? status;
  final int order;
  final String? created;
  final String? closed;

  /// How many entries the feed has.
  final int entries;

  /// How many pictures the folder holds.
  final int images;

  /// The header of the file cannot be read: the title comes from the folder.
  final bool headerBroken;

  /// Another live folder has the same number.
  final bool duplicate;

  /// The session that holds the item, `<vendor> <id>`, or null.
  final String? session;

  /// The process of [session], when the helper knows it: the holder is the
  /// row of that process whatever conversation it shows now, and not
  /// another row of the same conversation (task 179).
  final TrackerProcess? sessionProcess;

  /// How the holder works. The list says the mode the item works in: a
  /// task of an epic works in the epic's, whatever its own header says.
  final TrackerMode mode;

  /// The owner's tags of a task, in the order written; none for an epic.
  /// «добавить задачам теги. при нажатии на тег, показывать все задачи по
  /// этому тегу» (task 30 of the tracker, 2026-11-30).
  final List<String> tags;

  /// The owner's kind of a task; none for an epic, a release or a task
  /// with no type.
  final TrackerTypeKey? type;

  /// The values of a task's fields as its header writes them, by the key
  /// of their field (task 425): every `field.<key>` line, those its type
  /// does not declare too. Its type's declarations say which are shown and
  /// how ([TrackerWorkflowRef.fieldsOf], [trackerFieldReading]).
  final Map<String, String> fields;

  /// What a session started on the item is called, by the project's own rule
  /// (`TrackerSessionNames` of the helper, task 496): its ticket, or
  /// `tez#12`. Null from a helper from before it.
  final String? sessionName;

  /// The key of the stage of its cycle the item is on, or null before its
  /// first ([TrackerList.workflow] says the cycles).
  final String? stage;

  /// The stages it entered, and those it passed over, by key.
  final List<String> entered;
  final List<String> skipped;

  /// The gate the owner accepted since the item last entered it, by key:
  /// on a task's last stage, the owner's word is said, and the task waits
  /// for its session to close it.
  final String? accepted;

  /// The session the helper told of the owner's acceptance of a task's last
  /// stage: its holder, or the epic's lead with the holder gone. While it
  /// lives the word is with it, and a second «Accept» is stale.
  final String? heard;

  /// The process of [heard], when the helper knows it: the word is with
  /// that process's row, not another row of the same conversation (task
  /// 179).
  final TrackerProcess? heardProcess;

  /// What the session that handed the item over advises the owner to press
  /// on its acceptance, and why ([adviceReason], task 267): the window
  /// stars that press. None for no advice, or one from an older helper.
  final TrackerStageAdvice? advice;
  final String? adviceReason;

  /// How many of the owner's comments on what a task changed are open (task
  /// 382); none from a helper that does not count them.
  final int openComments;

  /// The gate an epic waits for the owner at, by key.
  final String? atGate;

  /// Whether the item lives by the stages: one from before them does not.
  final bool marked;

  /// Whether the item is a release: no status, no tasks inside its folder.
  final bool isRelease;

  /// Whether the item is a periodic task (task 84): no status of a task, no
  /// stages; its header is [routine].
  final bool isRoutine;

  /// A periodic task's header; none for any other item, or one this build
  /// cannot read.
  final TrackerRoutine? routine;

  /// The review the app runs of a task (task 390); none for none.
  final TrackerReviewRun? reviewRun;

  /// What started a closed routine read from the archive's row, which has no
  /// header (task 393).
  final RoutineKind archivedKind;

  /// What starts a routine: its header's rule says so, or the archive's row
  /// of a closed one.
  RoutineKind get routineKind => routine?.kind ?? archivedKind;

  /// A periodic task's edit waiting for the owner (task 334).
  RoutineEditOpen? get editOpen => routine?.editOpen;

  /// The routine whose run added this task, by its key (task 426).
  final String? routineOrigin;

  /// A routine's key (task 426); null for any other item.
  final String? routineKey;

  /// What the window's tabs, pages and links name it by: a routine's key,
  /// any other item's number.
  TrackerRef get ref => switch (routineKey) {
    final String key => TrackerRoutineKey(key),
    null => TrackerNumber(number),
  };

  /// Whether the item is a task: not an epic, a release or a periodic
  /// task.
  bool get isTask => !isEpic && !isRelease && !isRoutine;

  /// The number of the release a task is in, its first; null for the
  /// rest.
  final int? release;

  /// The other releases a task is in, in order (task 420); none for the
  /// rest.
  final List<int> alsoIn;

  /// Every release a task is in: [release], then [alsoIn].
  List<int> get releases => [?release, ...alsoIn];

  /// Whether a release is the next one.
  final bool next;

  /// The number of the release a task was found in.
  final int? foundIn;

  /// The tasks a waiting task waits on, by number; empty for the rest
  /// (task 135).
  final List<int> waits;

  /// When its wait ended with no epic's lead alive to hear it: the panel
  /// shows the task as one the owner may go on with, until it is taken,
  /// its status changes or the owner opens its tab (task 135).
  final String? woke;

  /// The offers sessions made the owner on the item, in their order, and
  /// where each stands; none for an item with no offer (task 167).
  final List<TrackerOfferMark> offers;

  /// The numbers of [offers] that wait for the owner's press: while any
  /// does, the item does not close.
  List<int> get openOffers => [
    for (final offer in offers)
      if (offer.state == TrackerOfferState.open) offer.number,
  ];

  /// The numbers of the questions the owner has to answer (task 267): while
  /// any waits, the item goes to no next stage and its acceptance is held.
  List<int> get openQuestions => [
    for (final offer in offers)
      if (offer.state == TrackerOfferState.ask) offer.number,
  ];

  /// The numbers of all the questions that wait for the owner's answer,
  /// those they may leave among them.
  List<int> get askedQuestions => [
    for (final offer in offers)
      if (offer.state.isQuestion && offer.state.waits) offer.number,
  ];

  /// The numbers of the findings and questions that wait for the owner.
  List<int> get waitingOffers => [
    for (final offer in offers)
      if (offer.state.waits) offer.number,
  ];

  /// Where offer [number] of the item stands; none for one [offers] does
  /// not name.
  TrackerOfferState? offerState(int number) =>
      offers.where((offer) => offer.number == number).firstOrNull?.state;

  /// The item's file and the names in its folder as the helper's scan
  /// found them: another stamp is another text, header or file of this
  /// item, an edit made in an editor too. Empty for an archived item and
  /// from a helper from before it (task 159).
  final String stamp;

  /// A task's counts on the stage with limits it stands on or stopped at
  /// (task 72); none without them.
  final TrackerItemLimits? limits;

  /// The holder a closed item had when it closed, `claude <id>` or
  /// `codex <thread>` as [session] names one; null for one closed with
  /// nobody holding it (task 182).
  final String? heldBy;

  /// The holders that held the item and let go of it, each once, in the
  /// order they did (task 182): a Conversation reads a file named alone in
  /// their folders after its own tasks' ones.
  final List<String> heldBefore;

  /// The place of its close among the closes of its tracker a session
  /// held, counted up from 1: of two closed in one second, as [closed]
  /// names it, the later has the greater (the first review of task 182,
  /// finding 6). Null while open, for one closed with nobody holding it,
  /// and from a helper from before it.
  final int? closeOrder;

  /// Whether the task waits for the owner's answer to a stop at a stage's
  /// limit (task 72): on review, or at work with its time run out.
  bool get stoppedAtLimit => limits?.over != null && waitSince != null;

  /// Whether the task is at work with its stage's time run out (task 72):
  /// its session finishes what runs, and the owner decides whether to stop
  /// it or go on.
  bool get timeRanOut =>
      status == TrackerStatus.working &&
      limits?.over == TrackerOverReason.time &&
      waitSince != null;

  /// The status its pill shows: review for one whose time ran out, which
  /// calls the owner as one handed over does («плашка «ЖДЁТ ТЕБЯ» … как
  /// у сданной задачи», the design of task 72).
  TrackerStatus? get shownStatus => timeRanOut ? TrackerStatus.review : status;

  /// The number of the owner's wait it is in, while it waits for the owner
  /// (on review, a task at work stopped for time, or an epic at a gate): an
  /// "Accept stage" names it, and one pressed in a wait gone by is refused.
  final int? waitSince;

  /// The wait of a task at work on a gate the owner let it go on at with
  /// «Continue», the session's call answered: «Accept stage» there names it
  /// (task 231, Б1, and its first review, finding 8).
  final int? resumedWait;

  /// Whether the task carries [tag], whatever its case, as the helper keeps
  /// each tag once, composed (`TrackerFormat.tags`).
  bool tagged(String tag) {
    final lower = tag.toLowerCase();
    return tags.any((own) => own.toLowerCase() == lower);
  }
}

/// Task numbers as the tracker writes them: `#10, #12`.
String trackerTaskNumbers(List<int> numbers) =>
    numbers.map((number) => '#$number').join(', ');

/// The most parts of typed tags the window sends, as the helper's route
/// takes them.
const trackerTagParts = 64;

/// The most code points of one part the window sends: four bytes each at
/// most, under the 2048 the helper's route takes, and far past the forty
/// characters it keeps of a tag.
const trackerTagPartRunes = 400;

/// What the window sends of [text] typed for a task's tags: the parts
/// between commas, trimmed, empty ones dropped, no more than
/// [trackerTagParts], each of [trackerTagPartRunes] code points at most.
/// The helper alone makes them tags (`TrackerFormat.tags`: a leading `#`
/// dropped, composed, cut to forty characters, each once whatever its
/// case, twenty at most): two norms, the window's and the helper's, once
/// cut an emoji in half and dropped a twin of a tag the other kept
/// (codex's review of task 30, 2026-11-30).
List<String> trackerTagsOf(String text) => [
  for (final part in text.split(','))
    if (part.trim() case final tag when tag.isNotEmpty)
      tag.runes.length <= trackerTagPartRunes
          ? tag
          : String.fromCharCodes(tag.runes.take(trackerTagPartRunes)),
].take(trackerTagParts).toList();

/// The tracker of one project as the helper listed it.
final class TrackerList {
  const TrackerList({
    required this.project,
    required this.exists,
    required this.revision,
    required this.items,
    required this.aliases,
    required this.notes,
    this.git = TrackerGitState.ok,
    this.isSeenByGit = false,
    this.archiveVersion,
    this.archiveWritable = false,
    this.archivedCounts = const {},
    this.archivedReleaseCounts = const {},
    this.workflow,
    this.routines = const [],
    this.routineArchive = const [],
    this.sessionBase,
  });

  factory TrackerList.fromJson(Map<String, Object?> json) => TrackerList(
    project: json['project']! as String,
    exists: json['exists'] as bool? ?? false,
    revision: json['revision'] as int? ?? 0,
    items: List.unmodifiable([
      for (final item in (json['items'] as List<Object?>? ?? const []))
        if (item is Map<String, Object?>) TrackerItem.fromJson(item),
    ]),
    aliases: Map.unmodifiable({
      for (final entry
          in (json['aliases'] as Map<String, Object?>? ?? const {}).entries)
        if (entry.value case final String path) entry.key: path,
    }),
    notes: json['notes'] as String?,
    sessionBase: json['session_base'] as String?,
    git: TrackerGitState.fromWire(json['git']),
    isSeenByGit: json['seen_by_git'] as bool? ?? false,
    archiveVersion: _archiveOf(json)['version'] as String?,
    archiveWritable: _archiveOf(json)['writable'] as bool? ?? false,
    archivedCounts: Map.unmodifiable({
      for (final MapEntry(key: epic, value: count)
          in (_archiveOf(json)['epics'] as Map<String, Object?>? ?? const {})
              .entries)
        if ((int.tryParse(epic), count) case (
          final int number,
          final Map<String, Object?> count,
        ))
          number: (
            done: (count['done'] as num?)?.toInt() ?? 0,
            dropped: (count['dropped'] as num?)?.toInt() ?? 0,
          ),
    }),
    archivedReleaseCounts: Map.unmodifiable({
      for (final MapEntry(key: release, value: count)
          in (_archiveOf(json)['releases'] as Map<String, Object?>? ?? const {})
              .entries)
        if ((int.tryParse(release), count) case (
          final int number,
          final num count,
        ))
          number: count.toInt(),
    }),
    workflow: switch (json['workflow']) {
      final Map<String, Object?> workflow => TrackerWorkflowRef.fromJson(
        workflow,
      ),
      _ => null,
    },
    routines: List.unmodifiable(
      [
          for (final item in (json['routines'] as List<Object?>? ?? const []))
            if (item is Map<String, Object?>) TrackerItem.fromJson(item),
        ].where((item) => item.routineKey != null).toList()
        ..sort((a, b) => a.routineKey!.compareTo(b.routineKey!)),
    ),
    routineArchive: List.unmodifiable([
      for (final row in (json['routine_archive'] as List<Object?>? ?? const []))
        if (row is Map<String, Object?>)
          ?TrackerRoutineArchiveRow.tryFromJson(row),
    ]),
  );

  static Map<String, Object?> _archiveOf(Map<String, Object?> json) =>
      json['archive'] as Map<String, Object?>? ?? const {};

  final String project;

  /// Whether the project has a tracker, `.saqlume/tracker/`. Its routines are
  /// listed without one too.
  final bool exists;

  /// Restarts at zero with the helper, so it is compared for difference.
  final int revision;
  final List<TrackerItem> items;

  /// Old folder path to new one, both relative to `.saqlume/tracker/`.
  final Map<String, String> aliases;
  final String? notes;

  /// Whether git lets the tracker be changed.
  final TrackerGitState git;

  /// Whether the project's git sees `.saqlume` though the helper named it in
  /// `info/exclude`, and a `git add -A` there would take it.
  final bool isSeenByGit;

  /// The version of the archive's index (the git hash of its blob), which
  /// the window reads by pages (`tracker_archive`); null while the helper
  /// has no index read.
  final String? archiveVersion;

  /// What a new session of the project is called: its short name or its
  /// folder's (task 496). Null from a helper from before it.
  final String? sessionBase;

  /// Whether a change that writes the archive's index can be made now.
  final bool archiveWritable;

  /// How many archived tasks of each epic are done and dropped, by the
  /// epic's number.
  final Map<int, ({int done, int dropped})> archivedCounts;

  /// How many archived tasks each release has, by the release's number: a
  /// task done is archived in the same change. None from a helper from
  /// before the releases.
  final Map<int, int> archivedReleaseCounts;

  /// The workflow that applies to the project, once for every row; null
  /// from a helper from before the stages.
  final TrackerWorkflowRef? workflow;

  /// The live routines, closed ones too until their archive takes them,
  /// by key (task 426): apart from [items], with no number.
  final List<TrackerItem> routines;

  /// The closed routines, from their own archive, by key.
  final List<TrackerRoutineArchiveRow> routineArchive;

  /// Whether the project has a routine, live or closed.
  bool get hasRoutines => routines.isNotEmpty || routineArchive.isNotEmpty;

  /// The list once the tracker is deleted: the routines are not in it, and
  /// stay (task 616).
  TrackerList withoutTracker() => TrackerList(
    project: project,
    exists: false,
    revision: revision,
    items: const [],
    aliases: const {},
    notes: null,
    git: git,
    isSeenByGit: isSeenByGit,
    workflow: workflow,
    routines: routines,
    routineArchive: routineArchive,
    sessionBase: sessionBase,
  );

  /// The live routine of [key], null for none.
  TrackerItem? routine(String key) {
    for (final item in routines) {
      if (item.routineKey == key) return item;
    }
    return null;
  }

  /// The row of closed routine [key], null for none.
  TrackerRoutineArchiveRow? closedRoutine(String key) {
    for (final row in routineArchive) {
      if (row.key == key) return row;
    }
    return null;
  }

  /// The item [ref] names among the live ones: a numbered item, or a
  /// routine by its key.
  TrackerItem? itemOf(TrackerRef ref) => switch (ref) {
    TrackerNumber(:final value) => _numberedItem(value),
    TrackerRoutineKey(:final value) => routine(value),
  };

  TrackerItem? _numberedItem(int number) {
    for (final item in items) {
      if (item.number == number) return item;
    }
    return null;
  }

  /// The tasks routine [key]'s runs added.
  List<TrackerItem> tasksOfRoutine(String key) => [
    for (final item in items)
      if (item.isTask && item.routineOrigin == key) item,
  ];

  List<TrackerItem> epics() => [
    for (final item in items)
      if (item.isEpic) item,
  ];

  /// The open releases: the next one first, then by number. A closed one is
  /// in the archive, not here.
  List<TrackerItem> releases() =>
      [
        for (final item in items)
          if (item.isRelease && item.closed == null) item,
      ]..sort((a, b) {
        if (a.next != b.next) return a.next ? -1 : 1;
        return a.number.compareTo(b.number);
      });

  /// The tasks of epic [epic], or the loose ones when it is null.
  List<TrackerItem> tasksOf(int? epic) => [
    for (final item in items)
      if (item.isTask && item.epic == epic) item,
  ];

  /// The tasks in release [release], in the list's order.
  List<TrackerItem> tasksOfRelease(int release) => [
    for (final item in items)
      if (item.isTask && item.releases.contains(release)) item,
  ];

  /// The count release [release]'s row shows, as [epicCount] does: done are
  /// its tasks done, archived ([archivedReleaseCounts]) and any still live;
  /// the total adds those open, deferred, waiting, at work, on review and
  /// returned: a
  /// deferred task holds its release as an open one does (task 76). Dropped
  /// ones and those of a status this build does not know count in neither.
  ({int done, int total}) releaseCount(int release) {
    var done = archivedReleaseCounts[release] ?? 0;
    var total = done;
    for (final task in tasksOfRelease(release)) {
      switch (task.status) {
        case TrackerStatus.done:
          done += 1;
          total += 1;
        case TrackerStatus.open ||
            TrackerStatus.deferred ||
            TrackerStatus.waiting ||
            TrackerStatus.working ||
            TrackerStatus.review ||
            TrackerStatus.returned:
          total += 1;
        case TrackerStatus.dropped || null:
          break;
      }
    }
    return (done: done, total: total);
  }

  /// The count epic [epic]'s row, bar and card show: done are its tasks
  /// done, live and archived; the total adds those open, waiting (task
  /// 135), at work, on review and returned. Dropped and deferred ones and those of a status
  /// this build does not know count in neither (a deferred one still keeps
  /// the epic open, task 76). A total of zero shows no count («Панель» of
  /// `docs/records/2026-11-30-tracker-archive-design.md`).
  ({int done, int total}) epicCount(int epic) {
    var done = archivedCounts[epic]?.done ?? 0;
    var going = 0;
    for (final task in tasksOf(epic)) {
      switch (task.status) {
        case TrackerStatus.done:
          done += 1;
        case TrackerStatus.open ||
            TrackerStatus.waiting ||
            TrackerStatus.working ||
            TrackerStatus.review ||
            TrackerStatus.returned:
          going += 1;
        case TrackerStatus.dropped || TrackerStatus.deferred || null:
          break;
      }
    }
    return (done: done, total: done + going);
  }

  /// How many tasks are neither done, dropped nor deferred.
  int openCount() => items
      .where(
        (item) =>
            item.isTask &&
            item.status != TrackerStatus.done &&
            item.status != TrackerStatus.dropped &&
            item.status != TrackerStatus.deferred,
      )
      .length;

  /// How many tasks are deferred.
  int deferredCount() => deferredTasks().length;

  /// The deferred tasks, the larger number first, as the helper's search
  /// of them answers a session.
  List<TrackerItem> deferredTasks() => [
    for (final item in items)
      if (item.isTask && item.status == TrackerStatus.deferred) item,
  ]..sort((a, b) => b.number.compareTo(a.number));
}

/// One stage of a cycle as the list says it: its key, its name, and
/// whether it waits for the owner ([gate]) and may be passed over
/// ([optional]).
final class TrackerStageMark {
  const TrackerStageMark({
    required this.id,
    required this.name,
    this.gate = false,
    this.optional = false,
    this.except = const {},
    this.rounds,
    this.limit,
    this.accept,
  });

  /// Null for a stage with no key.
  static TrackerStageMark? fromJson(Map<String, Object?> json) {
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    return TrackerStageMark(
      id: id,
      name: json['name'] as String? ?? id,
      gate: json['gate'] == true,
      optional: json['optional'] == true,
      except: Set.unmodifiable({
        for (final type in (json['except'] as List<Object?>? ?? const []))
          ?TrackerTypeKey.fromWire(type),
      }),
      rounds: (json['rounds'] as num?)?.toInt(),
      limit: switch (json['limit']) {
        final num seconds => Duration(seconds: seconds.toInt()),
        _ => null,
      },
      accept: switch (json['accept']) {
        final String phrase when phrase.isNotEmpty => phrase,
        _ => null,
      },
    );
  }

  final String id;
  final String name;
  final bool gate;
  final bool optional;

  /// The phrase that accepts this gate, in the user's language, without a
  /// number: «требования принимаю», on the last stage «задачу принимаю»
  /// (task 256). The helper says it, and reads it as it says it; none for
  /// a stage that is no gate.
  final String? accept;

  /// The stage's limit of rounds and of time (task 72); none without one.
  final int? rounds;
  final Duration? limit;

  /// The types of task this stage is not for (task 104): a task of one of
  /// them goes without it. Only a task cycle's stage has any.
  final Set<TrackerTypeKey> except;
}

/// Why a workflow file was passed over: the file, by where it comes from
/// (`project` or `user`) and its path, and the line the problem is on. A
/// file of types has its [name] in the folder of its level (task 424).
final class TrackerWorkflowProblem {
  const TrackerWorkflowProblem({
    required this.origin,
    required this.path,
    required this.line,
    required this.message,
    this.name,
  });

  factory TrackerWorkflowProblem.fromJson(Map<String, Object?> json) =>
      TrackerWorkflowProblem(
        origin: json['origin'] as String? ?? '',
        path: json['path'] as String? ?? '',
        line: (json['line'] as num?)?.toInt() ?? 0,
        message: json['message'] as String? ?? '',
        name: json['name'] as String?,
      );

  final String origin;
  final String path;
  final int line;
  final String message;

  /// The file of types the problem is of, as `types/post.md`; null for a
  /// workflow file.
  final String? name;
}

/// One workflow file as `tracker_workflow` describes it: whose it is
/// ([origin]: `project`, `user` or `standard`), where it is, whether it is
/// there, its version, why
/// it is passed over ([problem]) and what it is read with despite
/// ([warnings]). A file of types (task 424) has its [name] in the folder of
/// its level; a workflow file has none.
final class TrackerWorkflowFile {
  const TrackerWorkflowFile({
    required this.origin,
    required this.path,
    required this.exists,
    this.name,
    this.version,
    this.problem,
    this.warnings = const [],
  });

  factory TrackerWorkflowFile.fromJson(Map<String, Object?> json) {
    final origin = json['origin'] as String? ?? '';
    final path = json['path'] as String? ?? '';
    final name = json['name'] as String?;
    TrackerWorkflowProblem issue(Map<String, Object?> issue) =>
        TrackerWorkflowProblem.fromJson({
          ...issue,
          'origin': origin,
          'path': path,
          'name': name,
        });
    return TrackerWorkflowFile(
      origin: origin,
      path: path,
      exists: json['exists'] == true,
      name: name,
      version: (json['version'] as num?)?.toInt(),
      problem: switch (json['problem']) {
        final Map<String, Object?> problem => issue(problem),
        _ => null,
      },
      warnings: List.unmodifiable([
        for (final warning in (json['warnings'] as List<Object?>? ?? const []))
          if (warning is Map<String, Object?>) issue(warning),
      ]),
    );
  }

  final String origin;
  final String path;
  final bool exists;

  /// The file of types this is, as `types/post.md`; null for a workflow
  /// file.
  final String? name;

  final int? version;
  final TrackerWorkflowProblem? problem;
  final List<TrackerWorkflowProblem> warnings;
}

/// The workflow files as `tracker_workflow` answers after its action: the
/// one that applies ([origin]), every file looked at in search order, each
/// level's files of types after its workflow file, whether
/// the standard is newer than the copy that applies, what the applying file
/// is laid over ([base]: `user`, `project` or `standard`; null for a full
/// file), whose copy is the old one a newer standard is offered over
/// ([outdated], same values; null when none is), and the file the action
/// left to open ([path]), if it left one.
final class TrackerWorkflowState {
  const TrackerWorkflowState({
    required this.origin,
    this.files = const [],
    this.standardIsNewer = false,
    this.base,
    this.outdated,
    this.path,
    this.setupAlone = false,
    this.keepsSetup = false,
  });

  factory TrackerWorkflowState.fromJson(Map<String, Object?> json) =>
      TrackerWorkflowState(
        origin: json['origin'] as String? ?? 'standard',
        files: List.unmodifiable([
          for (final file in (json['files'] as List<Object?>? ?? const []))
            if (file is Map<String, Object?>)
              TrackerWorkflowFile.fromJson(file),
        ]),
        standardIsNewer: json['standard_is_newer'] == true,
        base: json['base'] as String?,
        outdated: json['outdated'] as String?,
        path: json['path'] as String?,
        setupAlone: json['setup'] == true,
        keepsSetup: json['keeps_setup'] == true,
      );

  /// The project's file says its short name and repositories alone, nothing
  /// of how its work goes (task 533): [origin], [base] and [outdated] are of
  /// what applies without it.
  final bool setupAlone;

  /// The project's file has a short name or repositories, which stay as its
  /// order of work goes or is written over.
  final bool keepsSetup;

  final String origin;
  final List<TrackerWorkflowFile> files;
  final bool standardIsNewer;
  final String? base;
  final String? outdated;
  final String? path;

  /// The workflow file of [origin] among [files], not a file of types;
  /// null when it was not looked at.
  TrackerWorkflowFile? fileOf(String origin) {
    for (final file in files) {
      if (file.origin == origin && file.name == null) return file;
    }
    return null;
  }

  /// Whether the file of [origin] is on the disk.
  bool has(String origin) => fileOf(origin)?.exists ?? false;

  /// Why each file there is passed over, in search order.
  List<TrackerWorkflowProblem> get problems => [
    for (final file in files)
      if (file.exists) ?file.problem,
  ];

  /// What each file there is read with despite, in search order.
  List<TrackerWorkflowProblem> get warnings => [
    for (final file in files)
      if (file.exists) ...file.warnings,
  ];
}

/// The workflow that applies to a project, as the list says it once for
/// every row: where it comes from ([origin]: `project`, `user` or
/// `standard`), why each file passed over was, and the stages of the
/// cycles of a task and of an epic. Not the texts: those are the sessions'.
final class TrackerWorkflowRef {
  const TrackerWorkflowRef({
    required this.origin,
    this.problems = const [],
    this.cycles = (task: const [], epic: const []),
    this.releaseCycle = const [],
    this.releasesOn = false,
    this.types,
    this.defaultType = TrackerTypeKey.feature,
    this.shortName,
    this.sessionFields,
    this.epicFields = const [],
  });

  factory TrackerWorkflowRef.fromJson(Map<String, Object?> json) {
    final cycles = json['cycles'] as Map<String, Object?>? ?? const {};
    final types = switch (json['types']) {
      final List<Object?> types => List<TrackerTypeInfo>.unmodifiable([
        for (final type in types)
          if (type is Map<String, Object?>) ?TrackerTypeInfo.fromJson(type),
      ]),
      _ => null,
    };
    return TrackerWorkflowRef(
      origin: json['origin'] as String? ?? 'standard',
      problems: List.unmodifiable([
        for (final problem in (json['problems'] as List<Object?>? ?? const []))
          if (problem is Map<String, Object?>)
            TrackerWorkflowProblem.fromJson(problem),
      ]),
      cycles: (
        task: trackerStageMarks(cycles['task']),
        epic: trackerStageMarks(cycles['epic']),
      ),
      releaseCycle: trackerStageMarks(cycles['release']),
      releasesOn: json['releases'] == true,
      types: types,
      defaultType: types == null
          ? TrackerTypeKey.feature
          : TrackerTypeKey.fromWire(json['default_type']),
      shortName: json['short_name'] as String?,
      sessionFields: switch (json['session_fields']) {
        final List<Object?> keys => List.unmodifiable(keys.whereType<String>()),
        _ => null,
      },
      epicFields: _fieldDecls(json['epic_fields']),
    );
  }

  final String origin;
  final List<TrackerWorkflowProblem> problems;

  /// The short name the project goes by in place of its folder's, its
  /// sessions' names beginning with it (tasks 496 and 533); null for none.
  final String? shortName;

  /// The keys of the fields a task's session is named by before its number;
  /// null from a helper of before task 533, which takes no short name of the
  /// window either.
  final List<String>? sessionFields;

  /// The fields an epic has, declared under the workflow's `# Эпик` (task
  /// 492); none from a helper of before it.
  final List<TrackerTypeFieldDecl> epicFields;

  /// The stages of the cycle of a task and of an epic, in order. A task's
  /// is the cycle of the workflow's `# Задача`, the [TrackerStageMark.except]
  /// of its stages as written: the feature's own, which a task of no type
  /// goes by; none when the project's workflow has no stages there
  /// (task 424).
  final ({List<TrackerStageMark> task, List<TrackerStageMark> epic}) cycles;

  /// The project's types of task (task 424): its list first, in order,
  /// then the types with a file the list does not name, each with the
  /// cycle the helper made of it. Null from a helper from before them,
  /// whose types are the three standard ones, each going by [cycles]'s
  /// task without the stages its [TrackerStageMark.except] names.
  final List<TrackerTypeInfo>? types;

  /// The type a new task is given when the owner chose none: the first
  /// [offered]. None when the project offers no type: the helper then
  /// refuses a new task, and says which file to mend.
  final TrackerTypeKey? defaultType;

  /// The type of [key] the project has; none for a key it has not, or
  /// from a helper from before the types.
  TrackerTypeInfo? type(TrackerTypeKey key) =>
      types?.where((type) => type.key == key).firstOrNull;

  /// The keys a task may be given, in the list's order: each type of the
  /// list that applies.
  List<TrackerTypeKey> get offered => switch (types) {
    final types? => [
      for (final type in types)
        if (type.offered) type.key,
    ],
    null => TrackerTypeKey.standard,
  };

  /// The stages of a release, in order: none when the workflow has no
  /// release cycle.
  final List<TrackerStageMark> releaseCycle;

  /// Whether releases accumulate the tasks done (`releases: accumulate`); a
  /// helper from before the releases says nothing, which reads as off.
  final bool releasesOn;

  /// The kind of cycle [item] goes by.
  static TrackerCycleKind kindOf(TrackerItem item) => item.isRelease
      ? TrackerCycleKind.release
      : (item.isEpic ? TrackerCycleKind.epic : TrackerCycleKind.task);

  /// The stages of the cycle of [kind].
  List<TrackerStageMark> cycle(TrackerCycleKind kind) => switch (kind) {
    TrackerCycleKind.task => cycles.task,
    TrackerCycleKind.epic => cycles.epic,
    TrackerCycleKind.release => releaseCycle,
  };

  /// The stages [item] goes by: the cycle of its kind (a release's, an
  /// epic's or a task's), as the helper's desk goes by them
  /// (`TrackerDesk.cycle(of:type:in:)`); null for an item from before the
  /// stages, with neither the mark ([TrackerItem.marked]) nor a stage, as
  /// the helper's desk tells them (`TrackerStageRules.signed`). A task of
  /// [type], when given, in place of its own: the kind the owner pressed,
  /// before the helper answers.
  ///
  /// A task's is its type's cycle as the helper made it (task 424); none
  /// for a type the project has not, or one that does not apply: such a
  /// task stands with no stages till its type is mended. A task of no type
  /// goes by the feature's whole cycle, [cycles]'s task, while the feature
  /// is offered, else by the first type offered. From a helper from before
  /// the types, by [cycles]'s task without the stages its type goes
  /// without (task 104).
  List<TrackerStageMark>? cycleOf(TrackerItem item, {TrackerTypeKey? type}) {
    if (!item.marked && trackerStageKey(item.stage) == null) return null;
    final kind = kindOf(item);
    if (kind != TrackerCycleKind.task) return cycle(kind);
    type ??= item.type;
    final types = this.types;
    if (types == null) {
      if (type == null) return cycles.task;
      return List.unmodifiable([
        for (final stage in cycles.task)
          if (!stage.except.contains(type)) stage,
      ]);
    }
    if (type != null) return this.type(type)?.cycle;
    if (this.type(TrackerTypeKey.feature)?.offered ?? false) {
      if (cycles.task.isNotEmpty) return cycles.task;
    }
    return types.where((type) => type.offered).firstOrNull?.cycle;
  }

  /// The type a task of [type] goes by, as [cycleOf] picks its cycle and
  /// the helper's desk its type (`TrackerDesk.typeChoice(of:in:)`): its
  /// own; for a task of none the feature while it is offered and the
  /// project's `# Задача` has stages, else the first type offered. None for
  /// a task of none from a helper from before the types, or with no type
  /// offered (task 425).
  TrackerTypeKey? typeOfTask(TrackerTypeKey? type) {
    if (type != null) return type;
    final types = this.types;
    if (types == null) return null;
    if ((this.type(TrackerTypeKey.feature)?.offered ?? false) &&
        cycles.task.isNotEmpty) {
      return TrackerTypeKey.feature;
    }
    return types.where((type) => type.offered).firstOrNull?.key;
  }

  /// The fields a task of [type] has: those of the type it goes by
  /// ([typeOfTask]); none for a type the project has not.
  List<TrackerTypeFieldDecl> fieldsOf(TrackerTypeKey? type) =>
      switch (typeOfTask(type)) {
        final key? => this.type(key)?.fields ?? const [],
        null => const [],
      };
}

/// The fields a type or the epics have, as the helper's summary lists them.
List<TrackerTypeFieldDecl> _fieldDecls(Object? json) => List.unmodifiable([
  for (final field in (json as List<Object?>? ?? const []))
    if (field is Map<String, Object?>) ?TrackerTypeFieldDecl.fromJson(field),
]);

/// The stages of a cycle as the helper lists them, each with a key.
List<TrackerStageMark> trackerStageMarks(Object? value) => List.unmodifiable([
  for (final stage in (value as List<Object?>? ?? const []))
    if (stage is Map<String, Object?>) ?TrackerStageMark.fromJson(stage),
]);

/// A type of task of a project as the list says it (task 424): its [key],
/// its [name] in the app's language, its [sign], the word of the app's set
/// or the name of its own picture beside its file, none for the default
/// one, the picture's file as the helper checked it ([icon]), none for
/// none or one that did not pass, its colour ([hue]), the level of its top
/// file ([origin]), what that file lies over ([base]), whether a task may
/// be given it ([offered]: the list names it and it applies), why it does
/// not apply ([problem]) and the cycle its tasks go by, none when it does
/// not.
final class TrackerTypeInfo {
  const TrackerTypeInfo({
    required this.key,
    required this.name,
    this.sign,
    this.icon,
    this.hue = SectionHue.grey,
    this.origin,
    this.missing = false,
    this.base,
    this.inherited,
    this.ownTags,
    this.offered = false,
    this.listed,
    this.file,
    this.fileProblem,
    this.problem,
    this.cycle,
    this.fields = const [],
  });

  /// Null for a key of no key's shape.
  static TrackerTypeInfo? fromJson(Map<String, Object?> json) {
    final key = TrackerTypeKey.fromWire(json['key']);
    if (key == null) return null;
    return TrackerTypeInfo(
      key: key,
      name: switch (json['name']) {
        final String name when name.isNotEmpty => name,
        _ => key.key,
      },
      sign: switch (json['sign']) {
        final String sign when sign.isNotEmpty => sign,
        _ => null,
      },
      icon: switch (json['icon']) {
        final Map<String, Object?> icon => TrackerTypeIcon.fromJson(icon),
        _ => null,
      },
      // A colour this build does not know is the grey, as a type with none.
      hue: switch (json['colour']) {
        final String colour => sectionHueNamed(colour) ?? SectionHue.grey,
        _ => SectionHue.grey,
      },
      origin: switch (json['origin']) {
        final String origin when origin.isNotEmpty => origin,
        _ => null,
      },
      // A helper of before says no origin at all, and of no type that no
      // file gives it.
      missing: json.containsKey('origin') && json['origin'] == null,
      base: switch (json['base']) {
        final String base when base.isNotEmpty => base,
        _ => null,
      },
      inherited: switch (json['inherited']) {
        final Map<String, Object?> look => TrackerTypeInherited.fromJson(look),
        _ => null,
      },
      ownTags: switch (json['own']) {
        final List<Object?> tags => {...tags.whereType<String>()},
        _ => null,
      },
      offered: json['offered'] == true,
      listed: json['listed'] as bool?,
      file: switch (json['file']) {
        final String file when file.isNotEmpty => file,
        _ => null,
      },
      fileProblem: switch (json['file_problem']) {
        final String problem when problem.isNotEmpty => problem,
        _ => null,
      },
      problem: switch (json['problem']) {
        final String problem when problem.isNotEmpty => problem,
        _ => null,
      },
      cycle: switch (json['cycle']) {
        final List<Object?> stages => trackerStageMarks(stages),
        _ => null,
      },
      // None from a helper from before task 425; a field of a kind this
      // build does not know is left out.
      fields: _fieldDecls(json['fields']),
    );
  }

  final TrackerTypeKey key;
  final String name;
  final String? sign;
  final TrackerTypeIcon? icon;
  final SectionHue hue;

  /// The level of the type's top file, `project`, `user` or `standard`:
  /// none when no file gives it ([missing]), and from a helper of before.
  final String? origin;

  /// Whether no file gives the type: a key of the list that none of the
  /// project's, the owner's or the standard files of types has, which the
  /// helper says by an origin of null. It is the window's type the project
  /// has not, and a key a new type may take (`newTrackerType`). False from
  /// a helper of before, which says no origin.
  final bool missing;

  /// What the top file of the type lies over, as the helper reads its
  /// chain (`typeBase`): none for a full file, the key of the type an
  /// addition `extends <key>` lies over, `below` for an addition over the
  /// same type of the level below. A sign or colour its file leaves out is
  /// then the base's.
  final String? base;

  /// The look the type would take were «Sign and colour…» to take the tags
  /// off the file it changes, as the helper builds it (`typeInherited`):
  /// an addition's base's, a full file's default, the type's own when the
  /// project has no file of it. None for a type that does not apply, and
  /// from a helper of before.
  final TrackerTypeInherited? inherited;

  /// The tags of `sign` and `colour` the file «Sign and colour…» changes
  /// names of its own, as the helper reads them (`typeOwnTags`): one that
  /// says what [inherited] does stays in the file (review of task 424,
  /// round 2, finding 4). Empty for a type of no file of the project; none
  /// for a type that does not apply, and from a helper of before.
  final Set<String>? ownTags;
  final bool offered;

  /// Whether the project's list names the type, applying or not (task 534);
  /// null from a helper of before, which takes no type away either.
  final bool? listed;

  /// Whether the type is in the project's list, as far as the helper says:
  /// one of before says only what applies and why the rest does not.
  bool get inList => listed ?? (offered || problem != null);

  /// The project's own file of the type, whole, to open: broken or not;
  /// null for a type the project has none of.
  final String? file;

  /// What is wrong with [file] while a lower file applies in its place.
  final String? fileProblem;
  final String? problem;
  final List<TrackerStageMark>? cycle;

  /// The fields the type declares, as its chain of files builds them, in
  /// their order (task 425).
  final List<TrackerTypeFieldDecl> fields;
}

/// [TrackerTypeInfo.inherited]: a [sign] as a heading names it, none for
/// the default, an own [icon] that passed, and a [hue].
final class TrackerTypeInherited {
  const TrackerTypeInherited({
    this.sign,
    this.icon,
    this.hue = SectionHue.grey,
  });

  factory TrackerTypeInherited.fromJson(Map<String, Object?> json) =>
      TrackerTypeInherited(
        sign: switch (json['sign']) {
          final String sign when sign.isNotEmpty => sign,
          _ => null,
        },
        icon: switch (json['icon']) {
          final Map<String, Object?> icon => TrackerTypeIcon.fromJson(icon),
          _ => null,
        },
        // A colour this build does not know is the grey, as a type's.
        hue: switch (json['colour']) {
          final String colour => sectionHueNamed(colour) ?? SectionHue.grey,
          _ => SectionHue.grey,
        },
      );

  final String? sign;
  final TrackerTypeIcon? icon;
  final SectionHue hue;
}

/// A type's own picture as the helper checked it: its whole [path], and
/// its [size] and the time it was [modified], seconds since 1970, by which
/// a picture changed in its place is drawn again.
final class TrackerTypeIcon {
  const TrackerTypeIcon({
    required this.path,
    required this.size,
    required this.modified,
  });

  /// Null for one with no path.
  static TrackerTypeIcon? fromJson(Map<String, Object?> json) {
    final path = json['path'];
    if (path is! String || path.isEmpty) return null;
    return TrackerTypeIcon(
      path: path,
      size: (json['size'] as num?)?.toInt() ?? 0,
      modified: (json['modified'] as num?)?.toDouble() ?? 0,
    );
  }

  final String path;
  final int size;
  final double modified;

  @override
  bool operator ==(Object other) =>
      other is TrackerTypeIcon &&
      other.path == path &&
      other.size == size &&
      other.modified == modified;

  @override
  int get hashCode => Object.hash(path, size, modified);
}

/// What a stage's key looks like, as the helper's `isKey` reads it.
final _stageKeyShape = RegExp(r'^[a-z0-9][a-z0-9-]{0,39}$');

/// [key] when it is a stage's key; none otherwise: the helper and the desk
/// take a key of another shape for no stage at all.
String? trackerStageKey(String? key) =>
    key != null && _stageKeyShape.hasMatch(key) ? key : null;

/// What a session is to hear of the owner's change, as the helper answers
/// it: the window prints [text] into the console of [session], the item's
/// holder, as it is, and tells the helper it did
/// (`tracker_events_seen`); one it does not print the helper leaves as a
/// note. See «Доставка» of `docs/records/2026-11-30-tracker-stages-design.md`.
final class TrackerStageEvent {
  const TrackerStageEvent({
    required this.id,
    required this.number,
    required this.session,
    required this.text,
    this.process,
  });

  /// The events of a change's [answer] the window can print: each with
  /// its id, its holder and its text. [field] `words` reads the notes of
  /// other sessions' entries a list carries instead (task 252).
  static List<TrackerStageEvent> listOf(
    Map<String, Object?> answer, {
    String field = 'events',
  }) => [
    for (final event in (answer[field] as List<Object?>? ?? const []))
      if (event case {
        'id': final String id,
        'number': final num number,
        'session': final String session,
        'text': final String text,
      })
        TrackerStageEvent(
          id: id,
          number: number.toInt(),
          session: session,
          text: text,
          process: TrackerProcess.fromJson(event['process']),
        ),
  ];

  /// `<number>-<count>`, as the text starts with it: `[event 3-1]`.
  final String id;
  final int number;
  final String session;
  final String text;

  /// The process of [session], when the helper knows it: the event goes into
  /// that process's console (task 179).
  final TrackerProcess? process;
}

/// The process a holder runs in, as the helper names it: its pid, and its
/// start in microseconds since the epoch. Two rows of one conversation are
/// two processes, and this says which of them holds (task 179).
final class TrackerProcess {
  const TrackerProcess({required this.pid, required this.startTime});

  /// The process [json] names, `{pid, start_time}`; null for anything else.
  static TrackerProcess? fromJson(Object? json) => switch (json) {
    {'pid': final num pid, 'start_time': final num start} => TrackerProcess(
      pid: pid.toInt(),
      startTime: start.toInt(),
    ),
    _ => null,
  };

  final int pid;
  final int startTime;

  /// The process of a row of [pid] started at [startedAt], to the
  /// millisecond the row keeps; null when the row has either not. The
  /// helper takes the session's own process for it.
  static TrackerProcess? ofRow(int? pid, DateTime? startedAt) =>
      pid == null || startedAt == null
      ? null
      : TrackerProcess(pid: pid, startTime: startedAt.microsecondsSinceEpoch);

  /// As the helper reads a process: `{pid, start_time}`.
  Map<String, Object?> toJson() => {'pid': pid, 'start_time': startTime};

  /// Whether a row of [pid], whose process started at [startedAt], is this
  /// process: a row's start is written to the millisecond.
  bool isRow(int? pid, DateTime? startedAt) =>
      pid == this.pid &&
      startedAt != null &&
      (startedAt.microsecondsSinceEpoch - startTime).abs() < 1000;

  @override
  bool operator ==(Object other) =>
      other is TrackerProcess &&
      other.pid == pid &&
      other.startTime == startTime;

  @override
  int get hashCode => Object.hash(pid, startTime);
}

/// One row of the archive's index: a task or an epic gone into the archive,

/// What started a closed routine, as its archive's row says: `once` for one of
/// one run (task 393), `manual` for one run by hand (task 522), `event` for one
/// on events (task 383), none of them for a repeating one.
RoutineKind _archivedKind(Map<String, Object?> json) => json['manual'] == true
    ? RoutineKind.manual
    : json['once'] == true
    ? RoutineKind.once
    : json['event'] == true
    ? RoutineKind.event
    : RoutineKind.periodic;

/// A closed routine as its own archive keeps it (task 426): by key, apart
/// from the tasks' archive.
final class TrackerRoutineArchiveRow {
  const TrackerRoutineArchiveRow({
    required this.key,
    required this.title,
    required this.status,
    this.created,
    this.closed,
    this.kind = RoutineKind.periodic,
  });

  /// One the helper wrote, null for one this build cannot read.
  static TrackerRoutineArchiveRow? tryFromJson(Map<String, Object?> json) {
    if (json case {'key': final String key}
        when routineKeyProblem(key) == null) {
      return TrackerRoutineArchiveRow(
        key: key,
        title: json['title'] as String? ?? '',
        status: switch (json['status']) {
          'done' => TrackerStatus.done,
          'dropped' => TrackerStatus.dropped,
          _ => null,
        },
        created: json['created'] as String?,
        closed: json['closed'] as String?,
        kind: _archivedKind(json),
      );
    }
    return null;
  }

  final String key;
  final String title;

  /// [TrackerStatus.done] or [TrackerStatus.dropped]; null for one this
  /// build does not know.
  final TrackerStatus? status;
  final String? created;
  final String? closed;

  /// What started it.
  final RoutineKind kind;

  /// The row as an item of a list, for its tab read only: no header was
  /// read, and it has no holder.
  TrackerItem toItem() => toRow().toItem();

  /// The row as the banner of a closed item's tab reads one: number 0, its
  /// [TrackerArchiveRow.routineKey] this key, its folder `routines/<key>`.
  TrackerArchiveRow toRow() => TrackerArchiveRow(
    number: 0,
    routineKey: key,
    isEpic: false,
    isRoutine: true,
    routineKind: kind,
    status: status,
    title: title,
    epic: null,
    path: 'routines/$key',
    created: created,
    closed: closed,
    commit: '',
  );
}

/// as the helper reads `.saqlume/tracker/archive.jsonl`.
final class TrackerArchiveRow {
  const TrackerArchiveRow({
    required this.number,
    required this.isEpic,
    required this.status,
    required this.title,
    required this.epic,
    required this.path,
    required this.created,
    required this.closed,
    required this.commit,
    this.isRelease = false,
    this.isRoutine = false,
    this.routineKind = RoutineKind.periodic,
    this.routineKey,
    this.routineOrigin,
    this.release,
    this.alsoIn = const [],
    this.type,
    this.tags = const [],
    this.cycle,
    this.stage,
    this.entered = const [],
    this.skipped = const [],
    this.heldBy,
    this.heldBefore = const [],
    this.closeOrder,
    this.fields = const {},
  });

  factory TrackerArchiveRow.fromJson(Map<String, Object?> json) {
    final isEpic = json['kind'] == 'epic';
    final isRelease = json['kind'] == 'release';
    return TrackerArchiveRow(
      number: json['number']! as int,
      isEpic: isEpic,
      isRelease: isRelease,
      // Task 84: a closed periodic task, and a task one's run added.
      isRoutine: json['kind'] == 'routine',
      routineKind: _archivedKind(json),
      routineOrigin: switch (json['routine']) {
        final String key when routineKeyProblem(key) == null => key,
        _ => null,
      },
      release: (json['release'] as num?)?.toInt(),
      alsoIn: _alsoIn(json),
      status: switch (json['status']) {
        _ when isEpic || isRelease => null,
        'done' => TrackerStatus.done,
        'dropped' => TrackerStatus.dropped,
        _ => null,
      },
      title: json['title'] as String? ?? '',
      epic: json['epic'] as int?,
      path: json['path'] as String? ?? '',
      created: json['created'] as String?,
      closed: json['closed'] as String?,
      commit: json['commit'] as String? ?? '',
      type: TrackerTypeKey.fromWire(json['type']),
      tags: TrackerItem._keys(json['tags']),
      cycle: switch (json['cycle']) {
        final List<Object?> stages => List.unmodifiable([
          for (final stage in stages)
            if (stage is Map<String, Object?>)
              ?TrackerStageMark.fromJson(stage),
        ]),
        _ => null,
      },
      stage: json['stage'] as String?,
      entered: TrackerItem._keys(json['entered']),
      skipped: TrackerItem._keys(json['skipped']),
      // None from a helper from before task 182, and in a row closed with
      // nobody holding it.
      heldBy: json['held_by'] as String?,
      // The sessions that let go of it before its close, and the place of
      // its close (the first review of task 182, findings 2 and 6): none
      // from a helper from before them.
      heldBefore: TrackerItem._keys(json['held_before']),
      closeOrder: (json['close_order'] as num?)?.toInt(),
      // None in a row from before task 425, and of a task of none.
      fields: trackerFieldValues(json['fields']),
    );
  }

  final int number;
  final bool isEpic;

  /// Whether the row is a release, closed and archived: no status, and its
  /// tasks are not in its folder.
  final bool isRelease;

  /// Whether the row is a closed periodic task (task 84).
  final bool isRoutine;

  /// What started a closed routine.
  final RoutineKind routineKind;

  /// The key of a closed routine, its row of the routines' archive
  /// ([TrackerRoutineArchiveRow.toRow], task 426), its [number] 0; none for
  /// a row of the tasks' archive.
  final String? routineKey;

  /// The routine whose run added the task, by its key (task 426); none for
  /// the rest.
  final String? routineOrigin;

  /// The number of the release a task was in, its first; null for the
  /// rest.
  final int? release;

  /// The other releases a task was in, in order (task 420).
  final List<int> alsoIn;

  /// Every release a task was in: [release], then [alsoIn].
  List<int> get releases => [?release, ...alsoIn];

  /// [TrackerStatus.done] or [TrackerStatus.dropped] for a task; null for
  /// an epic or a release, which are closed, and for a status this build
  /// does not know.
  final TrackerStatus? status;
  final String title;

  /// The number of the epic a task belonged to.
  final int? epic;

  /// Where its folder was, relative to `.saqlume/tracker/`.
  final String path;

  /// The stamps of its header as written, null where it had none.
  final String? created;
  final String? closed;

  /// The commit whose tree holds its folder as it was last.
  final String commit;

  /// A task's kind and tags as it closed with them (task 82).
  final TrackerTypeKey? type;
  final List<String> tags;

  /// The values of a task's fields as it closed with them, by key (task
  /// 425), as [TrackerItem.fields].
  final Map<String, String> fields;

  /// The stages of the cycle it went by, as the helper wrote them when it
  /// archived the row, or filled them in from its snapshot later; null
  /// from a helper from before task 82, which the helper fills in soon,
  /// and empty when its snapshot could not be read.
  final List<TrackerStageMark>? cycle;

  /// The stage it stood on, and the stages it entered and passed over.
  final String? stage;
  final List<String> entered;
  final List<String> skipped;

  /// The holder it had when it closed, `claude <id>` or `codex <thread>`,
  /// handed on with `/clear` as a live holder is; null for one closed with
  /// nobody holding it and for a row from before task 182. Its session's
  /// Conversation lists it among its done and dropped tasks.
  final String? heldBy;

  /// The holders that held it and let go of it before its close, handed
  /// on with `/clear` as [heldBy] is: their Conversations read a file named
  /// alone in its snapshot too, after their own tasks' ones.
  final List<String> heldBefore;

  /// The place of its close among the closes of its tracker a session
  /// held ([TrackerItem.closeOrder]); null with [heldBy] null and for a row
  /// from before the key.
  final int? closeOrder;

  /// The row as an item of a list, for a view that shows an item: its
  /// folder is [path]; no feed was read, and it has no holder.
  TrackerItem toItem() => TrackerItem(
    number: number,
    routineKey: routineKey,
    folder: path,
    isEpic: isEpic,
    isRelease: isRelease,
    isRoutine: isRoutine,
    archivedKind: routineKind,
    routineOrigin: routineOrigin,
    release: release,
    alsoIn: alsoIn,
    epic: epic,
    title: title,
    status: status,
    order: 0,
    created: created,
    closed: closed,
    entries: 0,
    images: 0,
    headerBroken: false,
    duplicate: false,
    type: type,
    tags: tags,
    fields: fields,
    stage: stage,
    entered: entered,
    skipped: skipped,
  );
}

/// The rows of the archive's index the window has read (`TrackerBook`).
/// [version] is the index's they are read at; until every page of it is
/// read, [complete] is false, and the rows of the version read before stay
/// among them.
final class TrackerArchiveRows {
  TrackerArchiveRows({
    required this.version,
    required List<TrackerArchiveRow> rows,
    required this.complete,
  }) : rows = List.unmodifiable(rows);

  final String version;
  final List<TrackerArchiveRow> rows;
  final bool complete;

  late final Map<int, TrackerArchiveRow> _byNumber = {
    for (final row in rows) row.number: row,
  };

  /// The row of [number], or null.
  TrackerArchiveRow? row(int number) => _byNumber[number];
}

/// One entry of a task's feed. [at] is the time of its heading
/// (`trackerWhen`), kept as written.
final class TrackerEntry {
  const TrackerEntry({
    required this.at,
    required this.author,
    required this.text,
    this.edited = false,
    this.foreign = false,
    this.typed = false,
    this.sent = false,
    this.seen = false,
    this.packet,
  });

  factory TrackerEntry.fromJson(Map<String, Object?> json) => TrackerEntry(
    at: json['at']! as String,
    author: json['author']! as String,
    text: json['text']! as String,
    edited: json['edited'] == true,
    foreign: json['foreign'] == true,
    typed: json['typed'] == true,
    sent: json['sent'] == true,
    seen: json['seen'] == true,
    packet: (json['packet'] as num?)?.toInt(),
  );

  final String at;
  final String author;
  final String text;

  /// Changed by the owner after a session read it, and not read again since.
  final bool edited;

  /// Written by a session other than the one that held the item then: not
  /// its holder, nor the lead of the epic it was (task 252).
  final bool foreign;

  /// The owner's words to the session at work on the item, typed into its
  /// console or sent from the feed and answered there: kept, and shown only
  /// when asked for (task 447).
  final bool typed;

  /// The owner's comment sent to the session at work, not answered yet; and
  /// whether that session has read it as it stands.
  final bool sent;
  final bool seen;

  /// The number of the packet of comments on the task's changes it is
  /// ([TrackerTask.lineComments], task 382): the window draws it of them, and
  /// [text] is empty.
  final int? packet;
}

/// One task or epic as its folder holds it now.
final class TrackerTask {
  const TrackerTask({
    required this.item,
    required this.folder,
    required this.body,
    required this.entries,
    required this.files,
    this.read = 0,
    this.archived = false,
    this.row,
    this.lost = false,
    this.tasks = const [],
    this.skipReasons = const {},
    this.visits = const [],
    this.epicTasks = const [],
    this.skippers = const {},
    this.nearAccepts = const [],
    this.runs = const [],
    this.commandChanged = false,
    this.script,
    this.scriptPrint,
    this.base,
    this.edits = const [],
    this.reviewLog,
    this.lineComments = LineComments.none,
    this.lineCommentsUnread = false,
  });

  factory TrackerTask.fromJson(Map<String, Object?> json) {
    final row = switch (json['row']) {
      // A closed routine's, of the routines' archive (task 426).
      final Map<String, Object?> row when row['key'] is String =>
        TrackerRoutineArchiveRow.tryFromJson(row)?.toRow(),
      final Map<String, Object?> row => TrackerArchiveRow.fromJson(row),
      _ => null,
    };
    return TrackerTask(
      item: switch ((json['item'], row)) {
        (final Map<String, Object?> item, _) => TrackerItem.fromJson(item),
        // A lost snapshot comes with its row alone.
        (_, final row?) => row.toItem(),
        _ => throw const FormatException('A task with neither item nor row.'),
      },
      folder: json['folder'] as String? ?? '',
      body: json['body'] as String? ?? '',
      entries: List.unmodifiable([
        for (final entry in (json['entries'] as List<Object?>? ?? const []))
          if (entry is Map<String, Object?>) TrackerEntry.fromJson(entry),
      ]),
      files: List.unmodifiable([
        for (final file in (json['files'] as List<Object?>? ?? const []))
          if (file is String) file,
      ]),
      read: (json['read'] as num?)?.toInt() ?? 0,
      archived: json['archived'] == true,
      row: row,
      lost: json['lost'] == true,
      tasks: List.unmodifiable([
        for (final task in (json['tasks'] as List<Object?>? ?? const []))
          if (task is Map<String, Object?>) TrackerArchiveRow.fromJson(task),
      ]),
      skipReasons: Map.unmodifiable({
        for (final MapEntry(:key, :value)
            in (json['skip_reasons'] as Map<String, Object?>? ?? const {})
                .entries)
          if (value is String) key: value,
      }),
      visits: TrackerStageVisit.listFromJson(json['stage_visits']),
      skippers: Map.unmodifiable({
        for (final MapEntry(:key, :value)
            in (json['skip_by'] as Map<String, Object?>? ?? const {}).entries)
          if (value case {'by': final String by})
            key: (
              by: by,
              at: switch (value['at']) {
                final String at => DateTime.tryParse(at),
                _ => null,
              },
            ),
      }),
      epicTasks: TrackerEpicTaskRow.listFromJson(json['epic_tasks']),
      nearAccepts: List.unmodifiable([
        for (final near in switch (json['near_accepts']) {
          final List<Object?> marks => marks,
          _ => const <Object?>[],
        })
          if (near
              case {
                'entry': final num entry,
                'stage': final String stage,
                'item': final num item,
              }
              when entry >= 0 && item > 0)
            (entry: entry.toInt(), stage: stage, item: item.toInt()),
      ]),
      // A periodic task's last runs, oldest first (task 84); none for any
      // other item.
      runs: List.unmodifiable([
        for (final line in switch (json['runs']) {
          final List<Object?> lines => lines,
          _ => const <Object?>[],
        })
          ?RoutineRunLine.tryFromJson(line),
      ]),
      commandChanged: json['command_changed'] == true,
      script: json['script'] as String?,
      scriptPrint: json['script_print'] as String?,
      base: json['base'] as String?,
      reviewLog: switch (json['review_log_path']) {
        final String path when path.isNotEmpty => path,
        _ => null,
      },
      lineComments:
          LineComments.tryFromJson(json['line_comments']) ?? LineComments.none,
      lineCommentsUnread: json['line_comments_unread'] == true,
      edits: List.unmodifiable([
        for (final edit in switch (json['edits']) {
          final List<Object?> edits => edits,
          _ => const <Object?>[],
        })
          ?TrackerEditFacts.tryFromJson(edit),
      ]),
    );
  }

  /// A periodic task's print as the helper counts it (task 334): an edit
  /// written over another is stale. None for any other item.
  final String? base;

  /// Where the log of the review the app runs of the task is (task 390),
  /// for the tab to open it as a file: while a program goes, where it
  /// writes; after, only a log still there.
  final String? reviewLog;

  /// What the helper says of a periodic task's edits beyond their notes
  /// (task 334); none for any other item.
  final List<TrackerEditFacts> edits;

  /// What the helper says of edit [number]; none for one it does not name.
  TrackerEditFacts? editFacts(int number) =>
      edits.where((edit) => edit.number == number).firstOrNull;

  /// A periodic task's script, `run.sh` in its folder, for the owner to read
  /// before Allow (question 20 of task 84); none when it has none.
  final String? script;

  /// The print of [script] as the helper read it, which Allow sends back:
  /// what the owner read is what is allowed.
  final String? scriptPrint;

  /// A periodic task's runner and command are not those the owner saved:
  /// it runs no more until the owner allows them (task 84).
  final bool commandChanged;

  /// What a periodic task's tab says of it as the panel's row would, in
  /// [project]: its header, its holder and its last run; none for any
  /// other item, or a header this build cannot read. Whether its run stands or
  /// goes lowered is in no header: [live] is the helper's own summary.
  RoutineTaskSummary? routineSummary(
    String project, {
    RoutineTaskSummary? live,
  }) {
    final routine = item.routine;
    if (routine == null) return null;
    return RoutineTaskSummary(
      project: project,
      key: item.routineKey ?? '',
      title: item.title,
      status: routine.status,
      runner: routine.runner,
      rule: routine.rule,
      // One on events whose file names no time may wait out the least between
      // its runs: the snapshot alone says till when.
      next:
          routine.next ??
          (routine.kind == RoutineKind.event ? live?.next : null),
      nextReason: routine.nextReason,
      phase: routine.phase,
      last: runs.reversed
          .where((run) => run.outcome != RoutineOutcome.missed)
          .firstOrNull,
      session: item.session,
      commandChanged: commandChanged,
      editsOpen: routine.editOpen == null ? 0 : 1,
      when: routine.when,
      due: routine.due,
      onReturn: routine.onReturn,
      run: live?.run,
      paused: live?.paused,
      pausable: live?.pausable ?? false,
      lowered: live?.lowered ?? false,
      asks: live?.asks ?? false,
      deaf: live?.deaf ?? const {},
      notWritten: live?.notWritten,
    );
  }

  /// A periodic task's last runs as its history has them, oldest first;
  /// none for any other item (task 84).
  final List<RoutineRunLine> runs;

  /// The owner's comments on what the task changed, sent to a session (task
  /// 382), and whether their file is there and cannot be read.
  final LineComments lineComments;
  final bool lineCommentsUnread;

  /// The packets of [lineComments] the feed has an entry of.
  Set<int> get packetsThere => {for (final entry in entries) ?entry.packet};

  final TrackerItem item;

  /// The whole path of its folder: for an archived item, of its snapshot in
  /// the helper's cache, to be read only; empty when the snapshot is
  /// [lost].
  final String folder;
  final String body;
  final List<TrackerEntry> entries;

  /// What else is in the folder, by name: pictures and documents.
  final List<String> files;

  /// How many of [entries], from the first, a session has read: the
  /// owner's among them are marked read.
  final int read;

  /// Read from the archive (`tracker_archived_task`): its [row] says how
  /// it was closed.
  final bool archived;
  final TrackerArchiveRow? row;

  /// The commit of an archived item is not in the tracker's history: there
  /// is no snapshot to read, only its [row].
  final bool lost;

  /// The archive's rows of an archived epic's tasks.
  final List<TrackerArchiveRow> tasks;

  /// Why each stage the item passes over now was passed over, by key: the
  /// reason of the latest skip.
  final Map<String, String> skipReasons;

  /// Its stays on its stages, in their order, for the card of a stage
  /// (task 322); empty when the helper sent none, as an older one, or an
  /// answer past a line, does.
  final List<TrackerStageVisit> visits;

  /// An epic's rows of its tasks, open and archived (task 322); empty for
  /// a task.
  final List<TrackerEpicTaskRow> epicTasks;

  /// Who skipped each stage it passes over now, and when, by key: the
  /// latest skip's (task 322).
  final Map<String, ({String by, DateTime? at})> skippers;

  /// The owner's entries of [entries] that meant to accept a gate, and
  /// did not (task 256), in their order. The feed offers «Accept» under
  /// each; a later entry of the owner's takes it away. In an epic's feed
  /// one may be a task's of the epic: the words typed into the lead's
  /// console go there. Empty, the helper read no such entry.
  final List<TrackerNearAccept> nearAccepts;
}

/// The owner's entry of a feed that meant to accept gate [stage] item
/// [item] waits at, and that the tracker did not count (task 256): its
/// place [entry] among the feed's entries.
typedef TrackerNearAccept = ({int entry, String stage, int item});

/// A change the window asks of the tracker. Absent values are left out of the
/// wire form, except where [TrackerPlace] says otherwise.
sealed class TrackerChange {
  const TrackerChange();

  Map<String, Object?> toJson();
}

/// Makes the `.saqlume/tracker/` folder.
final class TrackerCreate extends TrackerChange {
  const TrackerCreate();

  @override
  Map<String, Object?> toJson() => {'kind': 'create'};
}

/// Deletes entry [entry] of item [number]'s feed, counted from 0, with the
/// pictures only it showed. [at] and [author] are its heading as the window
/// read it: the helper refuses when the feed has changed since (the owner's
/// word of 2026-11-20 in TODO.md: «добавь удаление комментариев»).
final class TrackerDeleteEntry extends TrackerChange {
  const TrackerDeleteEntry({
    required this.ref,
    required this.entry,
    required this.at,
    required this.author,
  });

  /// The item it is of: a routine by its key (task 426).
  final TrackerRef ref;
  final int entry;
  final String at;
  final String author;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'delete_entry',
    ...trackerRefPayload(ref),
    'entry': entry,
    'at': at,
    'author': author,
  };
}

/// Deletes file [name] of item [number]'s folder, with its name from the
/// header's `agent_files` and every note of the feed that says a session
/// put it: «а как удалить файл из задачи?» (the owner, 2026-11-30). The
/// helper refuses a picture the request or a comment shows.
final class TrackerDeleteFile extends TrackerChange {
  const TrackerDeleteFile({required this.ref, required this.name});

  /// The item it is of: a routine by its key (task 426).
  final TrackerRef ref;
  final String name;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'delete_file',
    ...trackerRefPayload(ref),
    'name': name,
  };
}

/// A task, last in its list when [after] is null.
final class TrackerAddTask extends TrackerChange {
  const TrackerAddTask({
    required this.title,
    this.epic,
    this.body,
    this.after,
    this.slug,
    this.tags = const [],
    this.type,
    this.deferred = false,
    this.delivered = true,
  });

  final int? epic;
  final String title;
  final String? body;
  final int? after;

  /// The new task's kind; none when null.
  final TrackerTypeKey? type;

  /// Whether the task is put off from the start.
  final bool deferred;

  /// The folder's name after the number, as [TrackerRenameFolder] gives it;
  /// null takes the title's.
  final String? slug;

  /// Written into the new task's header as [TrackerSetTags] writes them.
  final List<String> tags;

  /// False when the window has not typed the note into the holder's console:
  /// the helper then leaves the holder a note itself.
  final bool delivered;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'add_task',
    'epic': ?epic,
    'title': title,
    'body': ?body,
    'after': ?after,
    'slug': ?slug,
    if (tags.isNotEmpty) 'tags': tags,
    'type': ?type?.key,
    if (deferred) 'deferred': true,
    if (!delivered) 'delivered': false,
  };
}

/// An epic, last when [after] is null.
final class TrackerAddEpic extends TrackerChange {
  const TrackerAddEpic({required this.title, this.body, this.after, this.slug});

  final String title;
  final String? body;
  final int? after;

  /// As [TrackerAddTask.slug].
  final String? slug;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'add_epic',
    'title': title,
    'body': ?body,
    'after': ?after,
    'slug': ?slug,
  };
}

/// A new title or body; one left null stays as it is.
final class TrackerEdit extends TrackerChange {
  const TrackerEdit({required this.ref, this.title, this.body});

  /// The item it is of: a routine by its key (task 426).
  final TrackerRef ref;
  final String? title;
  final String? body;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'edit',
    ...trackerRefPayload(ref),
    'title': ?title,
    'body': ?body,
  };
}

final class TrackerSetStatus extends TrackerChange {
  const TrackerSetStatus({
    required this.number,
    required this.status,
    this.seen,
    this.delivered = true,
  });

  final int number;
  final TrackerStatus status;

  /// The epic's tasks on review the window asked the owner about before
  /// closing it, by number; null when it asked about none.
  final List<int>? seen;

  /// See [TrackerAddTask.delivered].
  final bool delivered;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'set_status',
    'number': number,
    'status': status.name,
    'seen': ?seen,
    if (!delivered) 'delivered': false,
  };
}

/// The owner's "Accept stage" of item [number], pressed while it waited in
/// wait [since] ([TrackerItem.waitSince]): the helper refuses one from a
/// wait gone by. The holder hears of it by an event
/// ([TrackerStageEvent]), not by words of the window's.
final class TrackerAcceptStage extends TrackerChange {
  const TrackerAcceptStage({
    required this.number,
    required this.stage,
    required this.since,
    this.composition,
    this.skip,
  });

  final int number;
  final String stage;
  final int since;

  /// The key of the next stage, when the owner lets the session pass it
  /// over as they accept this one (task 267).
  final String? skip;

  /// The tasks of a release the owner accepted the composition of, by
  /// number, when [stage] is one a release's composition is accepted at;
  /// null for any other acceptance.
  final List<int>? composition;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'accept_stage',
    'number': number,
    'stage': stage,
    'since': since,
    'composition': ?composition,
    'skip': ?skip,
  };
}

/// The owner's answer to a stop at a stage's limit (task 72), as
/// `stage_limit` names it.
enum TrackerLimitAction {
  stop('stop'),
  oneMore('one_more'),
  anew('anew');

  const TrackerLimitAction(this.wire);

  final String wire;
}

/// The owner's answer [action] to the stop of task [number] at stage
/// [stage], pressed while it waited in wait [since]: the helper refuses one
/// from a wait gone by. The holder hears of it by an event.
final class TrackerStageLimitPress extends TrackerChange {
  const TrackerStageLimitPress({
    required this.number,
    required this.stage,
    required this.since,
    required this.action,
  });

  final int number;
  final String stage;
  final int since;
  final TrackerLimitAction action;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'stage_limit',
    'number': number,
    'stage': stage,
    'since': since,
    'action': action.wire,
  };
}

/// A release the owner names: "New release…". The helper numbers it.
final class TrackerNewRelease extends TrackerChange {
  const TrackerNewRelease({required this.title});

  final String title;

  @override
  Map<String, Object?> toJson() => {'kind': 'new_release', 'title': title};
}

/// Puts task [number] into release [release]: its number, `'next'` for the
/// next one, or null to take it out of its release. [from] is the release
/// it leaves, when it is in more than one; [add] puts it into [release]
/// beside the ones it is in (task 420).
final class TrackerMoveToRelease extends TrackerChange {
  const TrackerMoveToRelease({
    required this.number,
    required this.release,
    this.from,
    this.add = false,
  }) : assert(release == null || release == 'next' || release is int),
       assert(!add || (release != null && from == null));

  final int number;
  final Object? release;
  final int? from;
  final bool add;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'move_to_release',
    'number': number,
    // Always sent: null says "out of its release".
    'release': release,
    'from': ?from,
    if (add) 'add': true,
  };
}

/// Sets the release task [number] was found in, or null for none.
final class TrackerSetFoundIn extends TrackerChange {
  const TrackerSetFoundIn({required this.number, required this.release});

  final int number;
  final int? release;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'set_found_in',
    'number': number,
    'release': release,
  };
}

/// The owner's [title] of open release [number], typed on its tab: the
/// helper writes it as its lead's `set_release {title}` does, the note
/// saying the owner did. Refused for a closed release and with releases
/// off.
final class TrackerRetitleRelease extends TrackerChange {
  const TrackerRetitleRelease({required this.number, required this.title});

  final int number;
  final String title;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'retitle_release',
    'number': number,
    'title': title,
  };
}

/// The owner's "Return" of item [number] to [stage], the current one or
/// one before it, with [text], the owner's words, first in the feed. The
/// holder hears of it by an event ([TrackerStageEvent]).
final class TrackerReturnToStage extends TrackerChange {
  const TrackerReturnToStage({
    required this.number,
    required this.stage,
    this.text,
    this.images = const [],
    this.files = const [],
  });

  final int number;
  final String stage;
  final String? text;

  /// The pictures and the files of the owner's words, as [TrackerComment]
  /// has them (task 647).
  final List<String> images;
  final List<String> files;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'return_to_stage',
    'number': number,
    'stage': stage,
    'text': ?text,
    if (images.isNotEmpty) 'images': images,
    if (files.isNotEmpty) 'files': files,
  };
}

/// One comment of a packet ([TrackerLineComments]): of a new place, or more
/// words to one sent before.
sealed class LineCommentSent {
  const LineCommentSent({required this.text});

  final String text;

  Map<String, Object?> toJson();
}

/// A comment put on [place]; [id] is the window's own, given with the first
/// letter of its draft.
final class NewLineComment extends LineCommentSent {
  const NewLineComment({
    required this.id,
    required this.place,
    required super.text,
  });

  final String id;
  final LinePlace place;

  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'place': place.toJson(),
    'text': text,
  };
}

/// More words to comment [comment] of the task, by its number.
final class MoreToLineComment extends LineCommentSent {
  const MoreToLineComment({required this.comment, required super.text});

  final int comment;

  @override
  Map<String, Object?> toJson() => {'comment': comment, 'text': text};
}

/// The owner's comments on the lines task [number] changed, all in one
/// entry of its feed (task 382). [id] is the packet's own: sent again after
/// an answer that did not come, it is the same one. With [returning] the
/// task goes back to that stage with them.
final class TrackerLineComments extends TrackerChange {
  const TrackerLineComments({
    required this.number,
    required this.id,
    this.words = '',
    required this.comments,
    this.returning,
    this.delivered = true,
  });

  final int number;
  final String id;
  final String words;
  final List<LineCommentSent> comments;
  final String? returning;

  /// See [TrackerAddTask.delivered]; of a return its event tells.
  final bool delivered;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'line_comments',
    'number': number,
    'packet': {
      'id': id,
      if (words.isNotEmpty) 'words': words,
      'comments': [for (final comment in comments) comment.toJson()],
    },
    'returning': ?returning,
    if (!delivered) 'delivered': false,
  };
}

/// The owner is done with comment [comment] on the changes of task [number],
/// or opens it again. No session hears of it.
final class TrackerCloseLineComment extends TrackerChange {
  const TrackerCloseLineComment({
    required this.number,
    required this.comment,
    required this.closed,
  });

  final int number;
  final int comment;
  final bool closed;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'line_comment_closed',
    'number': number,
    'comment': comment,
    'closed': closed,
  };
}

/// The owner's choice of how the session of an epic works.
final class TrackerSetMode extends TrackerChange {
  const TrackerSetMode({
    required this.number,
    required this.mode,
    this.delivered = true,
  });

  final int number;
  final TrackerMode mode;

  /// See [TrackerAddTask.delivered].
  final bool delivered;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'set_mode',
    'number': number,
    'mode': mode.name,
    if (!delivered) 'delivered': false,
  };
}

/// The owner's "Waits on…" of task [number]: it waits on the tasks
/// [waits], by number, whoever held it (task 135). The helper refuses a
/// list it does not take with the reason (`tracker_bad_wait`,
/// `tracker_wait_cycle`). "Lift the wait" is [TrackerSetStatus] open.
final class TrackerSetWaits extends TrackerChange {
  const TrackerSetWaits({
    required this.number,
    required this.waits,
    this.delivered = true,
  });

  final int number;
  final List<int> waits;

  /// See [TrackerAddTask.delivered].
  final bool delivered;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'set_waits',
    'number': number,
    'waits': waits,
    if (!delivered) 'delivered': false,
  };
}

/// The owner opened the tab of task [number], whose wait ended with nobody
/// to hear it ([TrackerItem.woke]): the panel stops calling them to it
/// (task 135).
final class TrackerLookedAt extends TrackerChange {
  const TrackerLookedAt({required this.number});

  final int number;

  @override
  Map<String, Object?> toJson() => {'kind': 'looked_at', 'number': number};
}

/// The owner's decision on offer [offer] of item [number] (task 167). The
/// helper answers a [TrackerOfferDecision.task] with the number of the task
/// it made (`task`) and, made in another project, that project's path
/// (`task_project`; `project` is the list's own); an offer decided already
/// is refused (`tracker_offer_decided`). The holder hears of every decision
/// as of the owner's other words (task 181): typed into its console, which
/// wakes a session waiting, or, when the window types nothing, as the
/// helper's note ([delivered]); the answer's `noted` says whether the
/// helper left one, and `note_for` names the holder whose note the box
/// would not take.
final class TrackerDecideOffer extends TrackerChange {
  const TrackerDecideOffer({
    required this.number,
    required this.offer,
    required this.decision,
    this.delivered = true,
  });

  final int number;
  final int offer;
  final TrackerOfferDecision decision;

  /// See [TrackerAddTask.delivered].
  final bool delivered;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'decide_offer',
    'number': number,
    'offer': offer,
    'decision': decision.name,
    if (!delivered) 'delivered': false,
  };
}

/// The owner's decision on edit [edit] of periodic task [number] (task
/// 334): [base], the print of the task the card showed, which the helper
/// checks the edit against; [scriptPrint], for an edit of the runner, the
/// command or the script, the print the owner's Allow read, as the helper
/// sent it.
final class TrackerDecideEdit extends TrackerChange {
  const TrackerDecideEdit({
    required this.ref,
    required this.edit,
    required this.decision,
    required this.base,
    this.scriptPrint,
  });

  /// The item it is of: a routine by its key (task 426).
  final TrackerRef ref;
  final int edit;
  final TrackerEditDecision decision;
  final String base;
  final String? scriptPrint;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'decide_edit',
    ...trackerRefPayload(ref),
    'edit': edit,
    'decision': decision.name,
    'base': base,
    'script_print': ?scriptPrint,
  };
}

/// The owner's answer to question [offer] of item [number] (task 267): the
/// option pressed, counted from 1, whose words [said] are, or their own
/// words, [said] with no [option]. Told to the holder as a decision on an
/// offer is ([TrackerDecideOffer]), `noted` and `note_for` in the answer
/// meaning the same; a question that ended is refused
/// (`tracker_offer_decided`).
final class TrackerAnswerQuestion extends TrackerChange {
  const TrackerAnswerQuestion({
    required this.number,
    required this.offer,
    required this.said,
    this.option,
    this.delivered = true,
  });

  final int number;
  final int offer;
  final int? option;
  final String said;

  /// See [TrackerAddTask.delivered].
  final bool delivered;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'answer_question',
    'number': number,
    'offer': offer,
    if (option case final option?) 'option': option else 'text': said,
    if (!delivered) 'delivered': false,
  };
}

/// The owner's kind of task [number]: changed, never taken away (task 82).
/// No session hears of it (task 76).
final class TrackerSetType extends TrackerChange {
  const TrackerSetType({required this.number, required this.type});

  final int number;
  final TrackerTypeKey type;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'set_type',
    'number': number,
    'type': type.key,
  };
}

/// The owner's tags of task [number], as a whole: none takes them all away.
/// No session hears of them.
final class TrackerSetTags extends TrackerChange {
  const TrackerSetTags({required this.number, required this.tags});

  final int number;
  final List<String> tags;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'set_tags',
    'number': number,
    'tags': tags,
  };
}

/// The owner's values of fields of task [number] (task 425), all in one
/// commit or none: each key a field of the task's type, its value a string,
/// a list of option keys for a `choices` field, or null to take it away.
/// [expected] is what the tab took each of them to be, the value of its own
/// edit still on its way included: the helper refuses an edit over a value
/// changed meanwhile, `tracker_field_changed`. The helper tells a live
/// holder itself: the window types nothing.
final class TrackerSetFields extends TrackerChange {
  const TrackerSetFields({
    required this.number,
    required this.fields,
    required this.expected,
  });

  final int number;
  final Map<String, Object?> fields;
  final Map<String, Object?> expected;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'set_fields',
    'number': number,
    'fields': fields,
    'expected': expected,
  };
}

/// The owner removes item [number] with its folder. An epic goes with its
/// tasks when [withTasks]; without, they come out of it to where it stood.
/// The helper does not give the number out again.
final class TrackerRemove extends TrackerChange {
  const TrackerRemove({
    required this.ref,
    this.withTasks = false,
    this.delivered = true,
  });

  /// The item it is of: a routine by its key (task 426).
  final TrackerRef ref;
  final bool withTasks;

  /// See [TrackerAddTask.delivered].
  final bool delivered;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'remove',
    ...trackerRefPayload(ref),
    if (withTasks) 'with_tasks': true,
    if (!delivered) 'delivered': false,
  };
}

/// The owner brings archived item [number] back among the open ones: a
/// task last in its epic when that is open, else last among the loose
/// ones; an epic alone, its tasks staying in the archive. The number stays.
final class TrackerReopen extends TrackerChange {
  const TrackerReopen({required this.ref, this.delivered = true});

  /// The item it is of: a routine by its key (task 426).
  final TrackerRef ref;

  /// See [TrackerAddTask.delivered].
  final bool delivered;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'reopen',
    ...trackerRefPayload(ref),
    if (!delivered) 'delivered': false,
  };
}

/// The owner deletes archived item [number] from the archive: its row
/// goes, the git history keeps it, and the number is not given out again.
/// An archived epic's tasks' rows go with it when [withTasks]; without,
/// they stay, in no epic.
final class TrackerForget extends TrackerChange {
  const TrackerForget({required this.ref, this.withTasks = false});

  /// The item it is of: a routine by its key (task 426).
  final TrackerRef ref;
  final bool withTasks;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'forget',
    ...trackerRefPayload(ref),
    if (withTasks) 'with_tasks': true,
  };
}

/// The owner takes an epic and its tasks off their session.
final class TrackerLetGo extends TrackerChange {
  const TrackerLetGo({required this.epic, this.delivered = true});

  final int epic;

  /// See [TrackerAddTask.delivered].
  final bool delivered;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'release',
    'epic': epic,
    if (!delivered) 'delivered': false,
  };
}

/// The owner removed the session [holder] names (`claude <id>` |
/// `codex <thread>`): everything it held is let go, each with the note
/// `session removed by owner` (task 193). Nobody is told: the holder is
/// gone for good. With [process], the row's, what another running process
/// holds under the same id stays (task 179); the helper finds the process
/// its row's start, kept to the millisecond, names.
final class TrackerReleaseHolder extends TrackerChange {
  const TrackerReleaseHolder({required this.holder, this.process});

  final String holder;
  final TrackerProcess? process;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'release_holder',
    'holder': holder,
    'process': ?process?.toJson(),
  };
}

/// An entry for the owner's feed; [images] are absolute paths of files the
/// helper copies into the folder.
final class TrackerComment extends TrackerChange {
  const TrackerComment({
    required this.ref,
    required this.text,
    this.images = const [],
    this.files = const [],
    this.reply,
    this.delivered = true,
  });

  /// The item it is of: a routine by its key (task 426).
  final TrackerRef ref;
  final String text;

  /// See [TrackerAddTask.delivered].
  final bool delivered;
  final List<String> images;

  /// Absolute paths of other files, which the helper copies into the folder
  /// under their own names and links after the pictures: «файлы
  /// в комментарии» (the owner, 2026-11-30, task 44). The files themselves
  /// stay where they are.
  final List<String> files;

  /// The entry the comment answers: the helper starts it with a quote of
  /// it (the owner's word of 2026-11-20 in TODO.md: «ответить на
  /// комментарий. в том числе на свой»).
  final TrackerEntryName? reply;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'comment',
    ...trackerRefPayload(ref),
    'text': text,
    if (images.isNotEmpty) 'images': images,
    if (files.isNotEmpty) 'files': files,
    if (reply case final reply?) 'reply': reply.toJson(),
    if (!delivered) 'delivered': false,
  };
}

/// An entry of a feed as the window read it: its place, counted from 0, and
/// its heading. The helper refuses a change of an entry that is no longer
/// there.
final class TrackerEntryName {
  const TrackerEntryName({
    required this.entry,
    required this.at,
    required this.author,
  });

  final int entry;
  final String at;
  final String author;

  Map<String, Object?> toJson() => {'entry': entry, 'at': at, 'author': author};
}

/// Changes entry [entry] of item [number]'s feed. With [text], its words
/// become [text], followed by the pictures of [keep] it showed and copies
/// of [images]; without, only the pictures not in [keep] leave it. An entry
/// left with nothing goes (the owner's words of 2026-11-20 in TODO.md:
/// «редактировать комментарий», «удалять картинки из сообщения»).
final class TrackerEditEntry extends TrackerChange {
  const TrackerEditEntry({
    required this.ref,
    required this.entry,
    required this.at,
    required this.author,
    this.text,
    this.keep = const [],
    this.images = const [],
    this.files = const [],
    this.sent = false,
    this.delivered = true,
  });

  /// The item it is of: a routine by its key (task 426).
  final TrackerRef ref;
  final int entry;
  final String at;
  final String author;
  final String? text;
  final List<String> keep;
  final List<String> images;

  /// Files that go as a comment's do ([TrackerComment.files]); only with
  /// [text].
  final List<String> files;

  /// Whether the entry was sent to the session at work on the item and
  /// waits for its answer ([TrackerEntry.sent]), or was answered while the
  /// owner was changing it: the session hears that it changed (task 447).
  final bool sent;

  /// See [TrackerAddTask.delivered]; said of an entry [sent] alone.
  final bool delivered;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'edit_entry',
    ...trackerRefPayload(ref),
    'entry': entry,
    'at': at,
    'author': author,
    'text': ?text,
    'keep': keep,
    if (images.isNotEmpty) 'images': images,
    if (files.isNotEmpty && text != null) 'files': files,
    if (sent && !delivered) 'delivered': false,
  };
}

/// Moves an item: into [epic] (null for top level), after the item [after]
/// (null for first).
final class TrackerPlace extends TrackerChange {
  const TrackerPlace({required this.number, this.epic, this.after});

  final int number;
  final int? epic;
  final int? after;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'place',
    'number': number,
    // Always sent: absent and null mean the same to the helper, but an
    // explicit null says "top level" without a reader's guess.
    'epic': epic,
    'after': ?after,
  };
}

final class TrackerRenameFolder extends TrackerChange {
  const TrackerRenameFolder({required this.number, required this.slug});

  final int number;
  final String slug;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'rename_folder',
    'number': number,
    'slug': slug,
  };
}

/// A task to import from a to-do list.
final class TrackerImportTask {
  const TrackerImportTask({required this.title, this.body});

  final String title;
  final String? body;

  Map<String, Object?> toJson() => {'title': title, 'body': ?body};
}

final class TrackerImportEpic {
  const TrackerImportEpic({required this.title, this.tasks = const []});

  final String title;
  final List<TrackerImportTask> tasks;

  Map<String, Object?> toJson() => {
    'title': title,
    'tasks': [for (final task in tasks) task.toJson()],
  };
}

/// Loose tasks first, then each epic with its tasks, in the given order.
final class TrackerImportTodo extends TrackerChange {
  const TrackerImportTodo({this.epics = const [], this.tasks = const []});

  final List<TrackerImportEpic> epics;
  final List<TrackerImportTask> tasks;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'import_todo',
    'epics': [for (final epic in epics) epic.toJson()],
    'tasks': [for (final task in tasks) task.toJson()],
  };
}

/// A session's advice on the acceptance it hands over (task 267):
/// «Accept». A skip of the stage after the session asks with a question,
/// a judge's verdict with it (task 266).
enum TrackerStageAdvice {
  accept;

  /// The advice the helper sends as [wire]; none for none, or one this
  /// window does not know.
  static TrackerStageAdvice? fromWire(Object? wire) => switch (wire) {
    'accept' => accept,
    _ => null,
  };
}

/// The fields of a new periodic task's settings as typed, kept in its
/// tab's draft (task 84): the runner and agent chosen, the words of the
/// rule, the command, the login, the model, the limit in minutes, and
/// whether it runs only while the owner is away and what its run does once
/// the owner is back (task 152), and where its command goes (task 522).
typedef RoutineFormText = ({
  RoutineRunner runner,
  String agent,
  String rule,
  String command,
  String login,
  String model,
  String limit,
  bool away,
  AwayReturn? onReturn,
  RoutinePlace place,
});

/// A periodic task's settings as the owner sets them (task 84): its rule
/// and zone, who runs it and with what, and the limit of a run. A setting
/// left out is not written: on a change, the header keeps what it had.
final class RoutineSettingsDraft {
  const RoutineSettingsDraft({
    required this.runner,
    this.rule,
    this.zone,
    this.command,
    this.agent,
    this.login,
    this.model,
    this.limit,
    this.away,
    this.onReturn,
    this.place,
  });

  /// The settings [routine]'s header has, to change one of them. The place
  /// of a command run by hand is said: what the owner allows is what they
  /// were shown, not what the header says by then (task 522).
  factory RoutineSettingsDraft.of(TrackerRoutine routine) =>
      RoutineSettingsDraft(
        runner: routine.runner,
        rule: routine.rule,
        zone: routine.zone,
        command: routine.command,
        agent: routine.agent,
        login: routine.login,
        model: routine.model,
        limit: routine.limit == 0 ? null : routine.limit,
        away: routine.whenAway ? true : null,
        place:
            routine.kind == RoutineKind.manual &&
                routine.runner == RoutineRunner.command
            ? routine.place
            : null,
      );

  final RoutineRunner runner;
  final String? rule;

  /// The IANA zone of a time-of-day rule.
  final String? zone;
  final String? command;
  final String? agent;
  final String? login;
  final String? model;

  /// The limit of a run, seconds.
  final int? limit;

  /// It runs only while the owner is away from the Mac (task 152): true
  /// sets the condition, false takes it away, null leaves it as the header
  /// has it — the helper keeps it for a save that does not name it.
  final bool? away;

  /// What its run does once the owner is back (task 152): a way to write,
  /// none of it to take the key away, so that the settings' holds; null
  /// leaves it as the header has it.
  final ({AwayReturn? way})? onReturn;

  /// Where its command goes (task 522); null leaves it as the header has it.
  final RoutinePlace? place;

  Map<String, Object?> toJson() => {
    'rule': ?rule,
    'zone': ?zone,
    'runner': runner.wire,
    'command': ?command,
    'agent': ?agent,
    'login': ?login,
    'model': ?model,
    'limit': ?limit,
    if (away case final away?) 'when': away ? 'away' : null,
    if (onReturn case (:final way)) 'on_return': way?.wire,
    if (place case final place?) 'place': place.wire,
  };
}

/// A new periodic task (task 84): [title], its text [body], [settings];
/// after task [after] of the list, or last.
final class TrackerAddRoutine extends TrackerChange {
  const TrackerAddRoutine({
    required this.key,
    required this.title,
    required this.settings,
    this.body,
  });

  /// Its key (task 426): its address and its folder's name, which never
  /// changes.
  final String key;
  final String title;
  final String? body;
  final RoutineSettingsDraft settings;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'add_routine',
    'key': key,
    'title': title,
    'body': ?body,
    'settings': settings.toJson(),
  };
}

/// The owner's change of routine [key] (task 84, by key since task 426).
sealed class TrackerRoutineChange extends TrackerChange {
  const TrackerRoutineChange({required this.key});

  final String key;

  /// The action the helper reads, and what goes with it.
  String get action;
  Map<String, Object?> get fields => const {};

  @override
  Map<String, Object?> toJson() => {
    'kind': 'routine',
    'routine': key,
    'action': action,
    ...fields,
  };
}

/// New settings; the same runner and command saved again allow a command
/// changed outside the window.
final class TrackerRoutineSettings extends TrackerRoutineChange {
  const TrackerRoutineSettings({
    required super.key,
    required this.settings,
    this.scriptPrint,
  });

  final RoutineSettingsDraft settings;

  /// The print of the task's script the owner read and allowed; none when
  /// they read none, and the script then waits for their Allow.
  final String? scriptPrint;

  @override
  String get action => 'settings';

  @override
  Map<String, Object?> get fields => {
    'settings': settings.toJson(),
    'script_print': ?scriptPrint,
  };
}

/// The next run once at [next], for [reason], instead of the rule's.
final class TrackerRoutineNextOnce extends TrackerRoutineChange {
  const TrackerRoutineNextOnce({
    required super.key,
    required this.next,
    this.reason,
  });

  final DateTime next;
  final String? reason;

  @override
  String get action => 'next_once';

  @override
  Map<String, Object?> get fields => {
    'next': routineMoment(next),
    'reason': ?reason,
  };
}

/// No runs till [TrackerRoutineResume].
final class TrackerRoutinePause extends TrackerRoutineChange {
  const TrackerRoutinePause({required super.key});

  @override
  String get action => 'pause';
}

/// Runs again, the next by the rule: after a pause, or after the condition
/// it waited for came.
final class TrackerRoutineResume extends TrackerRoutineChange {
  const TrackerRoutineResume({required super.key});

  @override
  String get action => 'resume';
}

/// Closes it, done or dropped: a run going is stopped, and it goes into the
/// archive.
final class TrackerRoutineClose extends TrackerRoutineChange {
  const TrackerRoutineClose({required super.key, required this.status})
    : assert(status == RoutineStatus.done || status == RoutineStatus.dropped);

  final RoutineStatus status;

  @override
  String get action => 'close';

  @override
  Map<String, Object?> get fields => {'status': status.wire};
}

/// A new moment of a routine of one run (task 393): its [rule],
/// `once YYYY-MM-DD HH:MM`, in [zone], the Mac's when none. The command's
/// Allow stays as it was.
final class TrackerRoutineOnceAt extends TrackerRoutineChange {
  const TrackerRoutineOnceAt({
    required super.key,
    required this.rule,
    this.zone,
  });

  final String rule;
  final String? zone;

  @override
  String get action => 'once_at';

  @override
  Map<String, Object?> get fields => {'rule': rule, 'zone': ?zone};
}

/// [moment] as the helper reads a time: ISO 8601 to the second with the
/// offset of the local zone, `2026-12-14T09:00:00+05:00`.
String routineMoment(DateTime moment) {
  final local = moment.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  final offset = local.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final minutes = offset.inMinutes.abs();
  return '${local.year.toString().padLeft(4, '0')}-${two(local.month)}-'
      '${two(local.day)}T${two(local.hour)}:${two(local.minute)}:'
      '${two(local.second)}$sign${two(minutes ~/ 60)}:${two(minutes % 60)}';
}
