import 'package:flutter/foundation.dart';

import '../tracker/tracker_session_offers.dart' show SessionOfferKey;

/// How the offers under a session's Conversation prompt were left (task
/// 219): [open] or folded, and the offer whose tab was [shown], none for
/// the first. Kept for the session's row as its History is
/// (`SessionPanes`), over a restart too; a new session starts folded.
///
/// [chosen] is the offer the owner chose that left the list while [shown]
/// stands in for it, its neighbour: back in the list, it is shown again
/// (task 283). A stage's acceptance goes as its session takes the handover
/// back and comes again under the same key; else the neighbour took its
/// place for good, and the owner found another offer on the tab they were
/// on. An acceptance is chosen with its [chosenStage]: one of the next
/// stage, under the same key, is not it. Their next choice forgets it, and
/// so does folding them.
@immutable
final class OffersPlace {
  const OffersPlace({
    this.open = false,
    this.shown,
    this.chosen,
    this.chosenStage,
  });

  final bool open;
  final SessionOfferKey? shown;
  final SessionOfferKey? chosen;
  final String? chosenStage;

  /// As a session with none of its own: nothing worth keeping.
  bool get isDefault => !open && shown == null && chosen == null;

  /// Opened where they were left.
  OffersPlace get opened => OffersPlace(
    open: true,
    shown: shown,
    chosen: chosen,
    chosenStage: chosenStage,
  );

  @override
  bool operator ==(Object other) =>
      other is OffersPlace &&
      other.open == open &&
      other.shown == shown &&
      other.chosen == chosen &&
      other.chosenStage == chosenStage;

  @override
  int get hashCode => Object.hash(open, shown, chosen, chosenStage);

  @override
  String toString() =>
      'OffersPlace(open: $open, shown: $shown, chosen: $chosen '
      '$chosenStage)';
}
