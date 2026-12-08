import '../ipc/protocol_codec.dart';
import 'protocol_values.dart';

/// A process as the helper re-identifies it: the PID alone is reusable, so the
/// start time and the owner travel with it everywhere a stop is discussed.
class ProcessIdentity {
  const ProcessIdentity({
    required this.pid,
    required this.startTime,
    required this.uid,
  });

  final int pid;
  final int startTime;
  final int uid;

  factory ProcessIdentity.fromJson(Map<String, Object?> json) =>
      ProcessIdentity(
        pid: requiredInt(json, 'pid'),
        startTime: requiredInt(json, 'start_time'),
        uid: requiredInt(json, 'uid'),
      );

  @override
  bool operator ==(Object other) =>
      other is ProcessIdentity &&
      other.pid == pid &&
      other.startTime == startTime &&
      other.uid == uid;

  @override
  int get hashCode => Object.hash(pid, startTime, uid);
}

/// Why the helper left a process out of a stop it was otherwise willing to run.
///
/// Held to `protocol/fixtures/stop-exclusion-reasons.json` from both sides, like
/// the other two vocabularies of a stop. This one keeps the raw word as well:
/// see [StopExclusion.reasonName].
enum StopExclusionReason {
  otherUID,
  pidReused,
  ambiguousPID,
  ambiguousIdentity,
  changedAncestry,
  missingRoot,
  cycle,
  invalidProcessGroup,
  reservedPID,
  protectedRole,
  explicitlyProtected,
  externalProcess,
  unsafeAncestor,
  newDescendant,
  snapshotUnavailable,

  /// A word from a later helper. Never sent, only read — and, alone among the
  /// vocabularies here, shown to the owner as it was spelled.
  unknown;

  static StopExclusionReason fromWire(Object? value) =>
      enumFromWireName(value, values) ?? unknown;
}

/// A process the helper refused to touch, and the word it used for why.
///
/// The raw word is kept beside the case: this list is a report about processes
/// deliberately left alive, and a reason nobody can account for is the one worth
/// reading literally. A general sentence would hide exactly the case that needs
/// looking at.
class StopExclusion {
  const StopExclusion({
    required this.identity,
    required this.reason,
    required this.reasonName,
  });

  final ProcessIdentity identity;
  final StopExclusionReason reason;
  final String reasonName;

  factory StopExclusion.fromJson(Map<String, Object?> json) {
    final reason = requiredString(json, 'reason');
    return StopExclusion(
      identity: ProcessIdentity.fromJson(requiredObject(json, 'identity')),
      reason: StopExclusionReason.fromWire(reason),
      reasonName: reason,
    );
  }
}

enum StopOperation { graceful, force }

/// Why the helper would not even issue a confirmation.
///
/// Held to `protocol/fixtures/stop-refusal-reasons.json` from both sides. It
/// used to be a bare string compared against seven literals, and the dialog for
/// the *result* compared its own vocabulary against those same seven — which is
/// how seven of the eight result reasons lost their sentence.
enum StopRefusalReason {
  sessionNotFound,

  /// The process is not on the machine any more, or its pid now belongs to
  /// something else. Nothing unsafe about it — there is simply nothing there.
  targetNotFound,
  snapshotUnavailable,
  unsafeTarget,
  secureIdentifierUnavailable,
  noRemainingTargets,
  previousResultUnavailable,
  capacityUnavailable,

  /// A word from a later helper. A refusal this build cannot name is still a
  /// refusal, and the general sentence is what the owner can act on.
  unknown;

  static StopRefusalReason fromWire(Object? value) =>
      enumFromWireName(value, values) ?? unknown;
}

/// Why a confirmed stop did not happen.
///
/// Held to `protocol/fixtures/stop-result-reasons.json` from both sides.
enum StopResultReason {
  unknownChallenge,
  expired,
  unauthorized,
  invalidated,
  snapshotUnavailable,
  auditUnavailable,
  noVerifiedTargets,
  cancelled,
  unknown;

  static StopResultReason fromWire(Object? value) =>
      enumFromWireName(value, values) ?? unknown;
}

/// How a stop that actually ran ended.
enum StopOutcome { completed, partial, cancelled }

class StopChallengeSummary {
  const StopChallengeSummary({
    required this.processCount,
    required this.residentBytes,
    this.childCount,
    this.pids,
  });

  final int processCount;
  final int residentBytes;

  /// How many processes call the target their parent and are not being stopped
  /// with it. Only a stop of one process says it; a session's stop takes the
  /// tree, and what it leaves behind it names one by one.
  final int? childCount;

  /// The processes a stop of processes will signal, by pid, in order: what
  /// the helper found of what the window named. A session's stop leaves it
  /// out.
  final List<int>? pids;

  factory StopChallengeSummary.fromJson(Map<String, Object?> json) =>
      StopChallengeSummary(
        processCount: requiredInt(json, 'process_count'),
        residentBytes: requiredByteCount(json, 'resident_bytes'),
        childCount: json['child_count'] == null
            ? null
            : requiredInt(json, 'child_count'),
        pids: json['pids'] == null ? null : _pids(json['pids']),
      );
}

List<int> _pids(Object? value) => switch (value) {
  final List<Object?> pids => [
    for (final pid in pids)
      if (pid is int) pid else throw FormatException('pid: $pid'),
  ],
  final other => throw FormatException('pids: $other'),
};

/// What is left of a question about a stop while the owner reads it: which of
/// its processes still run, and what they held when it was asked. The owner's
/// word of 2026-11-06, «если данные изменились, в окне это отобразится? или
/// будем закрывать уже несуществующие процессы?»
///
/// Not [live] is a question the helper no longer holds — answered, gone stale
/// — and says nothing of processes: the press finds out why.
class StopCheck {
  const StopCheck({
    required this.live,
    required this.processCount,
    required this.residentBytes,
    required this.pids,
  });

  final bool live;
  final int processCount;
  final int residentBytes;
  final List<int> pids;

  factory StopCheck.fromJson(Map<String, Object?> json) => StopCheck(
    live: switch (requiredString(json, 'state')) {
      'live' => true,
      'expired' => false,
      _ => throw invalidProtocolMessage(),
    },
    processCount: requiredInt(json, 'process_count'),
    residentBytes: requiredByteCount(json, 'resident_bytes'),
    pids: _pids(json['pids']),
  );
}

/// The helper's answer to a request to stop something.
///
/// Two shapes, because the helper builds two: a ready challenge carries an id,
/// a summary and an expiry together, and a refusal carries a reason and nothing
/// else (`StopCoordinator.prepare` and `rejectedChallenge`). Held as one flat
/// class, that invariant lived in a getter, and every caller that trusted the
/// getter still had to write `id!` beside it.
sealed class StopChallenge {
  const StopChallenge({required this.operation});

  final StopOperation operation;

  factory StopChallenge.fromJson(Map<String, Object?> json) {
    final operation = stopOperationFromJson(requiredString(json, 'operation'));
    return switch (requiredString(json, 'state')) {
      'ready' => StopChallengeReady(
        operation: operation,
        id: requiredString(json, 'id'),
        summary: StopChallengeSummary.fromJson(requiredObject(json, 'summary')),
        expiresAt: requiredDateTime(json, 'expires_at'),
      ),
      'rejected' => StopChallengeRejected(
        operation: operation,
        reason: StopRefusalReason.fromWire(json['reason']),
      ),
      _ => throw invalidProtocolMessage(),
    };
  }
}

/// The helper would do this, and this identifier has to come back for it to
/// happen.
final class StopChallengeReady extends StopChallenge {
  const StopChallengeReady({
    required super.operation,
    required this.id,
    required this.summary,
    required this.expiresAt,
  });

  final String id;
  final StopChallengeSummary summary;
  final DateTime expiresAt;
}

/// The helper would not, and this is the word it used.
final class StopChallengeRejected extends StopChallenge {
  const StopChallengeRejected({required super.operation, required this.reason});

  final StopRefusalReason reason;
}

/// What came of a confirmed stop.
///
/// The signal attempts the helper records for its audit are deliberately not
/// read here: the dialog answers "what is still running", and that is
/// [remaining].
sealed class StopResult {
  const StopResult({
    required this.operation,
    required this.exited,
    required this.remaining,
    required this.exclusions,
  });

  final StopOperation operation;
  final List<ProcessIdentity> exited;
  final List<ProcessIdentity> remaining;
  final List<StopExclusion> exclusions;

  factory StopResult.fromJson(Map<String, Object?> json) {
    final operation = stopOperationFromJson(requiredString(json, 'operation'));
    final exited = _identities(json, 'exited');
    final remaining = _identities(json, 'remaining');
    final exclusions = requiredObjectList(
      json,
      'exclusions',
    ).map(StopExclusion.fromJson).toList(growable: false);
    return switch (requiredString(json, 'state')) {
      'completed' || 'partial' || 'cancelled' => StopCarriedOut(
        operation: operation,
        id: requiredString(json, 'id'),
        outcome: switch (requiredString(json, 'state')) {
          'completed' => StopOutcome.completed,
          'partial' => StopOutcome.partial,
          _ => StopOutcome.cancelled,
        },
        exited: exited,
        remaining: remaining,
        exclusions: exclusions,
      ),
      'rejected' => StopRefused(
        operation: operation,
        // A refusal may or may not have got as far as an identifier of its own,
        // and nothing is escalated from a refusal either way.
        id: optionalString(json, 'id'),
        reason: StopResultReason.fromWire(json['reason']),
        exited: exited,
        remaining: remaining,
        exclusions: exclusions,
      ),
      _ => throw invalidProtocolMessage(),
    };
  }

  static List<ProcessIdentity> _identities(
    Map<String, Object?> json,
    String key,
  ) => List.unmodifiable(
    requiredObjectList(json, key).map(ProcessIdentity.fromJson),
  );
}

/// The helper signalled the tree, and this is what it found afterwards.
final class StopCarriedOut extends StopResult {
  const StopCarriedOut({
    required super.operation,
    required this.id,
    required this.outcome,
    required super.exited,
    required super.remaining,
    required super.exclusions,
  });

  final String id;
  final StopOutcome outcome;

  /// Whether anything survived the stop, which is the only condition under
  /// which a force stop may be offered at all. The identifier it would be
  /// escalated from is [id], and it is no longer a maybe.
  bool get canEscalate => remaining.isNotEmpty;
}

/// The helper refused the confirmation. Nothing was signalled.
final class StopRefused extends StopResult {
  const StopRefused({
    required super.operation,
    required this.id,
    required this.reason,
    required super.exited,
    required super.remaining,
    required super.exclusions,
  });

  final String? id;
  final StopResultReason reason;
}

StopOperation stopOperationFromJson(String operation) => switch (operation) {
  'graceful' => StopOperation.graceful,
  'force' => StopOperation.force,
  _ => throw invalidProtocolMessage(),
};
