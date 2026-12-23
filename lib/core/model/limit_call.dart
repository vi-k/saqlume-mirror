import 'protocol_values.dart';
import 'rule_catalogue.dart';
import 'rule_reason.dart';

/// What a call about a limit says: the first threshold, the second one, or
/// that the limit has reset.
enum LimitCallKind { low, critical, reset }

/// One thing the helper has to tell the owner about the limits of Claude and
/// codex (task 446). The helper decides that there is something to tell and
/// tells Telegram; the window shows the banner and says that it did.
class LimitCall {
  const LimitCall({
    required this.id,
    required this.kind,
    required this.facts,
    required this.announced,
    required this.quiet,
  });

  /// The same after a restart of the helper.
  final String id;
  final LimitCallKind kind;

  /// A line for each limit: a reset of the week takes the models' with it.
  final List<LimitFact> facts;

  /// Whether a window has shown the banner.
  final bool announced;

  /// The words grew after the banner was shown: one still in the notification
  /// centre takes the new ones without a sound, one put away stays away.
  final bool quiet;

  /// How much of the limit was used, in percent, when the helper called.
  double get used => facts.firstOrNull?.measurements.firstOrNull?.number ?? 0;

  /// Null for a call of a kind this build does not know, or one with nothing
  /// to say.
  static LimitCall? tryFromJson(Object? value) {
    if (value case {
      'id': final String id,
      'kind': final String kind,
      'facts': final List<Object?> facts,
    }) {
      final known = enumFromWireName(kind, LimitCallKind.values);
      final said = [for (final fact in facts) ?LimitFact.tryFromJson(fact)];
      if (known == null || said.isEmpty) return null;
      return LimitCall(
        id: id,
        kind: known,
        facts: List.unmodifiable(said),
        announced: value['announced'] == true,
        quiet: value['quiet'] == true,
      );
    }
    return null;
  }
}

/// One limit in a call: why, and how much was used.
class LimitFact {
  const LimitFact({required this.reason, required this.measurements});

  final RuleReason reason;
  final List<RuleMeasurement> measurements;

  static LimitFact? tryFromJson(Object? value) {
    if (value is! Map<String, Object?>) return null;
    final reason = RuleReason.fromJson(value['reason']);
    if (reason == null) return null;
    return LimitFact(
      reason: reason,
      measurements: RuleMeasurement.listFromJson(value['measurements']),
    );
  }
}
