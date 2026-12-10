import 'package:flutter/foundation.dart';

import '../tracker/tracker_session_offers.dart' show SessionOfferKey;

/// How the offers under a session's Conversation prompt were left (task
/// 219): [open] or folded, and the offer whose tab was [shown], none for
/// the first. Kept for the session's row as its History is
/// (`SessionPanes`), over a restart too; a new session starts folded.
@immutable
final class OffersPlace {
  const OffersPlace({this.open = false, this.shown});

  final bool open;
  final SessionOfferKey? shown;

  /// As a session with none of its own: nothing worth keeping.
  bool get isDefault => !open && shown == null;

  @override
  bool operator ==(Object other) =>
      other is OffersPlace && other.open == open && other.shown == shown;

  @override
  int get hashCode => Object.hash(open, shown);

  @override
  String toString() => 'OffersPlace(open: $open, shown: $shown)';
}
