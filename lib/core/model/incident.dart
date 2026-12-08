import 'package:flutter/foundation.dart' show listEquals;

import '../ipc/protocol_codec.dart';
import 'protocol_values.dart';
import 'rule_catalogue.dart';
import 'rule_reason.dart';

/// What a status says about an incident.
///
/// The list is held to `protocol/fixtures/incident-statuses.json` from both
/// sides. A word this build has no case for reads as [unknown], which the card
/// shows the way it shows an incident that is still open: the last thing known
/// about it is why it opened.
enum IncidentStatus {
  active,
  recovered,

  /// The helper's run ended before the rule could close this incident. How long
  /// it really held, and whether the condition ended at all, are not known —
  /// nobody was watching.
  interrupted,

  /// A word from a later build. Never sent, never stored: only read.
  unknown;

  static IncidentStatus fromWire(Object? value) =>
      enumFromWireName(value, values) ?? unknown;
}

/// How loud an incident is.
///
/// The list is held to `protocol/fixtures/severities.json` from both sides, the
/// way statuses are: on the helper's side it is `RuleSeverity`, and a word added
/// there and forgotten here would reach the owner as a light of the wrong
/// colour.
enum IncidentSeverity {
  warning,
  critical,

  /// A word from a later build. Never sent, never stored: only read.
  unknown;

  static IncidentSeverity fromWire(Object? value) =>
      enumFromWireName(value, values) ?? unknown;

  /// Whether this is the loud one — the red light, the red icon in the menu
  /// bar. A word this build cannot name is not it: reading ignorance as «the
  /// worst there is» would put the loudest mark the panel has on something
  /// nobody can name. That is what the raw string did before, and it is kept.
  bool get isCritical => this == critical;
}

class Incident {
  const Incident({
    required this.id,
    required this.ruleId,
    required this.severityName,
    required this.status,
    required this.message,
    required this.openedAt,
    required this.openedMessage,
    this.heldSince,
    this.closedAt,
    this.measurements = const [],
    this.openedMeasurements = const [],
    this.reason,
    this.openedReason,
  });

  final String id;
  final String ruleId;

  /// Kept as written. A severity this build cannot name still has to be shown
  /// as something rather than silently read as one it is not.
  final String severityName;

  IncidentSeverity get severity => IncidentSeverity.fromWire(severityName);
  final IncidentStatus status;
  final String message;
  final DateTime openedAt;

  /// What the incident said when it opened.
  ///
  /// A recovered incident's [message] is the reading that cleared it, which is by
  /// definition a healthy one — so on its own it can never explain why the alert
  /// ever fired.
  final String openedMessage;

  /// When the trouble began: the first bad reading of the streak, which is
  /// earlier than [openedAt] by the wait the rule makes before it may speak —
  /// and, for a rule that reads a window, by the age of the oldest sample its
  /// number was built from.
  ///
  /// The stretch a card shows is this one, because it is the stretch the message
  /// about the same incident names. Null on an incident written before the field
  /// existed, and the card falls back to [openedAt] there.
  final DateTime? heldSince;

  /// When the stretch this incident is about began.
  ///
  /// What the helper recorded, and [openedAt] for an incident from before it
  /// recorded anything. Everything that draws or says the stretch reads this —
  /// the card's period, the explanation's length, the ribbon under a chart — so
  /// that one trouble has one beginning wherever the owner meets it, including
  /// the message on his phone, which counts from the same moment.
  DateTime get troubleSince => heldSince ?? openedAt;

  /// When it closed, or null while it is still open.
  ///
  /// How long an incident held is the distance between two moments. With only the
  /// first, the age on a recovered card is a fact about today rather than about
  /// the incident.
  final DateTime? closedAt;

  /// What the latest observation measured, and what the one that opened this
  /// incident measured. Empty on an incident from before the helper carried them;
  /// the sentence is all there is for those, and it is shown instead.
  final List<RuleMeasurement> measurements;
  final List<RuleMeasurement> openedMeasurements;

  /// Why the rule spoke, and why it spoke when this incident opened.
  ///
  /// Absent on an incident written before the helper carried one, and it stays
  /// absent: a reason cannot be recovered after the fact, and guessing it from
  /// the text would be lying. Such an incident is shown by its stored sentence,
  /// which is what it always had.
  final RuleReason? reason;
  final RuleReason? openedReason;

  factory Incident.fromJson(Map<String, Object?> json) {
    final message = requiredString(json, 'message');
    // A helper from before this field answers without it, and one that inserted a
    // row before the column existed can answer with an empty one. Neither is an
    // error worth showing: the incident then says it opened with what it says now.
    final opened = json['opened_message'];
    return Incident(
      id: requiredString(json, 'id'),
      ruleId: requiredString(json, 'rule_id'),
      severityName: requiredString(json, 'severity'),
      status: IncidentStatus.fromWire(json['status']),
      message: message,
      openedAt: requiredDateTime(json, 'opened_at'),
      openedMessage: opened is String && opened.isNotEmpty ? opened : message,
      // Absent from a helper that predates the field and on a row written before
      // the column existed; read like the moment beside it, so a value that is
      // present and unreadable is refused rather than quietly dropped.
      heldSince: json['held_since'] == null
          ? null
          : requiredDateTime(json, 'held_since'),
      // Absent from a helper that predates the field, and absent on an incident
      // that is still open. Both mean the same thing here: nothing to say yet.
      // Present and not a moment is neither of those: read as absence, a closed
      // incident would look open and its age would be a lie about a number the
      // owner reads. It is refused like any other unreadable field.
      closedAt: json['closed_at'] == null
          ? null
          : requiredDateTime(json, 'closed_at'),
      measurements: RuleMeasurement.listFromJson(json['measurements']),
      openedMeasurements: RuleMeasurement.listFromJson(
        json['opened_measurements'],
      ),
      reason: RuleReason.fromJson(json['reason']),
      openedReason: RuleReason.fromJson(json['opened_reason']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Incident &&
      other.id == id &&
      other.ruleId == ruleId &&
      other.severityName == severityName &&
      other.status == status &&
      other.message == message &&
      other.openedAt == openedAt &&
      other.openedMessage == openedMessage &&
      other.heldSince == heldSince &&
      other.closedAt == closedAt &&
      listEquals(other.measurements, measurements) &&
      listEquals(other.openedMeasurements, openedMeasurements) &&
      other.reason == reason &&
      other.openedReason == openedReason;

  @override
  int get hashCode => Object.hash(
    id,
    ruleId,
    severityName,
    status,
    message,
    openedAt,
    openedMessage,
    heldSince,
    closedAt,
    Object.hashAll(measurements),
    Object.hashAll(openedMeasurements),
    reason,
    openedReason,
  );
}
