import '../ipc/protocol_codec.dart';
import 'load_desk.dart';

/// A project's queue as the helper's snapshot shows it (task 544): what it is
/// for, what the owner allowed it by, and its desk — the very one heavy runs
/// have ([LoadDesk]). Read softly, as the desk is: a queue this build cannot
/// read is left out and the rest stand. See `docs/architecture.md`, «Очереди
/// проекта».
final class ProjectQueue {
  const ProjectQueue({
    required this.project,
    required this.name,
    required this.purpose,
    required this.allowed,
    required this.desk,
    this.landing,
  });

  /// The project's main checkout, links resolved, whichever working copy a
  /// command was started in.
  final String project;
  final String name;
  final String purpose;
  final QueueAllowed allowed;
  final LoadDesk desk;

  /// How the project's branches are landed (task 545): on the queue of the
  /// branch they go into when none is named.
  final LandingRule? landing;

  /// The branch whose landings stand in it; null for a project's own queue.
  String? get branch => landingBranch(name);

  /// What the owner reads for its name.
  String get title => branch ?? name;

  /// One queue of the machine.
  String get id => queueId(project, name);

  /// Whether a command stands in it, or a place of it is taken: only an empty
  /// queue is removed.
  bool get busy => desk.taken > 0 || desk.waiting.isNotEmpty;

  ProjectQueue withDesk(LoadDesk desk) => identical(desk, this.desk)
      ? this
      : ProjectQueue(
          project: project,
          name: name,
          purpose: purpose,
          allowed: allowed,
          desk: desk,
          landing: landing,
        );

  static ProjectQueue? tryFromJson(Object? json) {
    try {
      final map = objectMap(json);
      final desk = LoadDesk.tryFromJson(map['desk']);
      if (desk == null) return null;
      return ProjectQueue(
        project: requiredString(map, 'project'),
        name: requiredString(map, 'name'),
        purpose: requiredString(map, 'purpose'),
        allowed: QueueAllowed.fromJson(requiredObject(map, 'allowed')),
        desk: desk,
        landing: LandingRule.from(map['landing']),
      );
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ProjectQueue &&
      other.project == project &&
      other.name == name &&
      other.purpose == purpose &&
      other.allowed == allowed &&
      other.desk == desk &&
      other.landing == landing;

  @override
  int get hashCode =>
      Object.hash(project, name, purpose, allowed, desk, landing);
}

/// How the window calls queue [name] of [project]. No path holds a nought.
String queueId(String project, String name) => '$project\u0000$name';

/// The branch whose landings queue [name] is of (task 545): the helper calls it
/// `@<branch>`, and no queue of a project's own begins so.
String? landingBranch(String name) =>
    name.startsWith('@') ? name.substring(1) : null;

/// The queues of [project] as the window lists them: by [kept], the names in
/// the order the owner left them, and then the rest — the branch the landings
/// go into when none is named, the other branches by name, the project's own in
/// the helper's order.
List<ProjectQueue> queuesInOrder(
  List<ProjectQueue>? queues,
  String? project, {
  List<String> kept = const [],
}) {
  final its = [
    for (final queue in queues ?? const <ProjectQueue>[])
      if (queue.project == project) queue,
  ];
  final fresh = [
    ...its.where((queue) => queue.landing != null),
    ...its
        .where((queue) => queue.landing == null && queue.branch != null)
        .toList()
      ..sort((one, other) => one.name.compareTo(other.name)),
    ...its.where((queue) => queue.landing == null && queue.branch == null),
  ];
  if (kept.isEmpty) return fresh;
  final byName = {for (final queue in fresh) queue.name: queue};
  return [
    for (final name in kept) ?byName.remove(name),
    // Those left, in the order they came: a removed key keeps the others'.
    ...byName.values,
  ];
}

/// The order to keep once [moved] is put before [beside] or after it among
/// [shown], the queues of a project as they stand; null where that changes
/// nothing, or where either of them is gone.
///
/// The names of [kept] not shown now stay in it, each right after the one it
/// stood after: a branch's queue comes and goes with its landings.
List<String>? queueOrderMoved({
  required List<String> kept,
  required List<String> shown,
  required String moved,
  required String beside,
  required bool before,
}) {
  if (moved == beside || !shown.contains(moved)) return null;
  final order = [
    for (final name in shown)
      if (name != moved) name,
  ];
  final at = order.indexOf(beside);
  if (at < 0) return null;
  order.insert(before ? at : at + 1, moved);
  if (order.indexOf(moved) == shown.indexOf(moved)) return null;
  for (final (at, name) in kept.indexed) {
    if (shown.contains(name)) continue;
    order.insert(at == 0 ? 0 : order.indexOf(kept[at - 1]) + 1, name);
  }
  return order;
}

/// How a branch takes in what its target got since.
enum LandingWay { rebase, merge }

/// How a project's branches are landed, as the owner allowed it or is asked to.
final class LandingRule {
  const LandingRule({required this.into, required this.by, this.check});

  /// Null for nothing there.
  static LandingRule? from(Object? json) {
    if (json == null) return null;
    final map = objectMap(json);
    final by = LandingWay.values.asNameMap()[map['by']];
    if (by == null) throw const FormatException('landing by');
    return LandingRule(
      into: requiredString(map, 'into'),
      by: by,
      check: optionalString(map, 'check'),
    );
  }

  /// The branch they go into when none is named.
  final String into;
  final LandingWay by;

  /// The command run before a merge; null for none.
  final String? check;

  @override
  bool operator ==(Object other) =>
      other is LandingRule &&
      other.into == into &&
      other.by == by &&
      other.check == check;

  @override
  int get hashCode => Object.hash(into, by, check);
}

/// What the owner allowed a queue by.
final class QueueAllowed {
  const QueueAllowed({required this.at, this.words, this.sessionName});

  factory QueueAllowed.fromJson(Map<String, Object?> json) => QueueAllowed(
    at: requiredDateTime(json, 'at'),
    words: optionalString(json, 'words'),
    sessionName: optionalString(json, 'session_name'),
  );

  final DateTime at;

  /// Their message; null when they pressed the button.
  final String? words;

  /// The session that asked for it.
  final String? sessionName;

  @override
  bool operator ==(Object other) =>
      other is QueueAllowed &&
      other.at == at &&
      other.words == words &&
      other.sessionName == sessionName;

  @override
  int get hashCode => Object.hash(at, words, sessionName);
}

enum QueueProposalKind { make, change, remove }

/// What a session asks to be done with a queue, waiting for the owner's press
/// (task 544).
final class QueueProposal {
  const QueueProposal({
    required this.id,
    required this.kind,
    required this.project,
    required this.name,
    this.places,
    this.purpose,
    this.placesWas,
    this.purposeWas,
    this.landing,
    this.landingWas,
    this.outside,
    this.outsideWas,
    this.session,
    this.sessionName,
    this.foreign = false,
    this.fromFile = false,
  });

  /// What `answer_queue_proposal` takes.
  final String id;
  final QueueProposalKind kind;
  final String project;
  final String name;

  /// What the queue would be; null for one to be removed.
  final int? places;
  final String? purpose;

  /// What it is now; null when there is none.
  final int? placesWas;
  final String? purposeWas;

  /// Of the project's landings, which have no places nor purpose: how they
  /// would go, and how they go now.
  final LandingRule? landing;
  final LandingRule? landingWas;

  /// Whether it is about how branches are landed, not about a queue.
  bool get ofLandings => name == '@';

  /// Of a queue shown and not kept (task 604), which is no project's: the
  /// command to be run for it, and the one run now.
  final String? outside;
  final String? outsideWas;

  /// Whether it is about a queue of another program.
  bool get ofOutside => project.isEmpty;

  /// The row of the session that asks, in the snapshot's agents.
  final String? session;
  final String? sessionName;

  /// The window cannot type into the session: it reads the answer with its
  /// next call.
  final bool foreign;

  /// No session asks: the project's `.saqlume/queues.json` says it, and the
  /// owner has not allowed that.
  final bool fromFile;

  /// Null for a proposal this build cannot read, one of a kind it does not
  /// know among them: the owner cannot allow what they are not shown.
  static QueueProposal? tryFromJson(Object? json) {
    try {
      final map = objectMap(json);
      final kind = QueueProposalKind.values.asNameMap()[map['kind']];
      if (kind == null) return null;
      final proposal = QueueProposal(
        id: requiredString(map, 'id'),
        kind: kind,
        project: requiredString(map, 'project'),
        name: requiredString(map, 'name'),
        places: _places(map, 'places'),
        purpose: optionalString(map, 'purpose'),
        placesWas: _places(map, 'places_was'),
        purposeWas: optionalString(map, 'purpose_was'),
        landing: LandingRule.from(map['landing']),
        landingWas: LandingRule.from(map['landing_was']),
        outside: optionalString(map, 'outside'),
        outsideWas: optionalString(map, 'outside_was'),
        session: optionalString(map, 'session'),
        sessionName: optionalString(map, 'session_name'),
        foreign: map['foreign'] == true,
        fromFile: map['from_file'] == true,
      );
      final whole =
          kind == QueueProposalKind.remove ||
          (proposal.ofOutside
              ? proposal.outside != null
              : proposal.ofLandings
              ? proposal.landing != null
              : proposal.places != null && proposal.purpose != null);
      return whole ? proposal : null;
    } on FormatException {
      return null;
    }
  }

  static int? _places(Map<String, Object?> json, String key) =>
      json[key] == null ? null : requiredInt(json, key);

  @override
  bool operator ==(Object other) =>
      other is QueueProposal &&
      other.id == id &&
      other.kind == kind &&
      other.project == project &&
      other.name == name &&
      other.places == places &&
      other.purpose == purpose &&
      other.placesWas == placesWas &&
      other.purposeWas == purposeWas &&
      other.landing == landing &&
      other.landingWas == landingWas &&
      other.outside == outside &&
      other.outsideWas == outsideWas &&
      other.session == session &&
      other.sessionName == sessionName &&
      other.foreign == foreign &&
      other.fromFile == fromFile;

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    project,
    name,
    places,
    purpose,
    placesWas,
    purposeWas,
    landing,
    landingWas,
    outside,
    outsideWas,
    session,
    sessionName,
    foreign,
    fromFile,
  );
}
