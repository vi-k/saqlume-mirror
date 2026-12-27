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
  });

  /// The project's main checkout, links resolved, whichever working copy a
  /// command was started in.
  final String project;
  final String name;
  final String purpose;
  final QueueAllowed allowed;
  final LoadDesk desk;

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
      other.desk == desk;

  @override
  int get hashCode => Object.hash(project, name, purpose, allowed, desk);
}

/// How the window calls queue [name] of [project]. No path holds a nought.
String queueId(String project, String name) => '$project\u0000$name';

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
    this.session,
    this.sessionName,
    this.foreign = false,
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

  /// The row of the session that asks, in the snapshot's agents.
  final String? session;
  final String? sessionName;

  /// The window cannot type into the session: it reads the answer with its
  /// next call.
  final bool foreign;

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
        session: optionalString(map, 'session'),
        sessionName: optionalString(map, 'session_name'),
        foreign: map['foreign'] == true,
      );
      final whole =
          kind == QueueProposalKind.remove ||
          (proposal.places != null && proposal.purpose != null);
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
      other.session == session &&
      other.sessionName == sessionName &&
      other.foreign == foreign;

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
    session,
    sessionName,
    foreign,
  );
}
