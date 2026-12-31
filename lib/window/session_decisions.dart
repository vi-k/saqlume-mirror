import 'package:flutter/foundation.dart';

import '../console/shell_terminal.dart';
import '../core/model/agent_session.dart';
import '../tracker/tracker_book.dart';
import '../tracker/tracker_model.dart';
import '../tracker/tracker_session_offers.dart';
import '../tracker/tracker_sessions.dart' show trackerHeardLive;
import 'tracker_held_tabs.dart' show rowTabsKey, trackerHolderTabs;

// What of a session waits for the owner's decision, for the sign on its row
// in the Agents block (task 643): its own question, and what the list under
// its Conversation's prompt holds.

/// What one decision a session waits for is.
enum SessionDecisionKind {
  /// The agent's question in its console or its Conversation.
  asked,

  /// The agent's question of permission.
  permission,

  /// A question on an item of the tracker ([SessionOfferKind.question]).
  question,

  /// A finding offered on one ([SessionOfferKind.finding]).
  finding,

  /// The stage one was handed over at ([SessionOfferKind.acceptance]).
  acceptance,

  /// An edit of a periodic task ([SessionOfferKind.edit]).
  edit,
}

/// One decision a session waits for: of a [kind], and of the tracker's
/// [item]; none for the agent's own question.
@immutable
final class SessionDecision {
  const SessionDecision(this.kind, [this.item]);

  final SessionDecisionKind kind;
  final TrackerRef? item;

  @override
  bool operator ==(Object other) =>
      other is SessionDecision && other.kind == kind && other.item == item;

  @override
  int get hashCode => Object.hash(kind, item);

  @override
  String toString() => 'SessionDecision(${kind.name} ${item?.written ?? ''})';
}

/// The question the agent of [session] waits on, or null. At most one: the
/// fields that tell of it are different views of the same stop.
///
/// Only of a session the owner started: one under a program asks that
/// program. One of the owner's in a terminal of another app counts.
///
/// A picker comes by the event a permission comes by, so what stands on the
/// screen names it, not the state.
SessionDecision? sessionOwnQuestion(AgentSession session) {
  if (session.startedBy != AgentSessionOrigin.owner) return null;
  if (session.picker != null || session.consoleQuestions.isNotEmpty) {
    return const SessionDecision(SessionDecisionKind.asked);
  }
  if (session.permissionAsk != null ||
      session.state == AgentSessionState.waitingPermission) {
    return const SessionDecision(SessionDecisionKind.permission);
  }
  // Codex's questions too: any message of the owner's puts out the time of
  // the asking, and the question stays open.
  return session.askingSince != null ||
          session.askedMidTurnSince != null ||
          session.codexQuestions.isNotEmpty
      ? const SessionDecision(SessionDecisionKind.asked)
      : null;
}

/// What waits for the owner on the items of the session whose row has the
/// key [key] ([rowTabsKey]): [held] its tasks and epics, [folder] its folder
/// whole. The one count of the session's Conversation and of its row, so the
/// two never differ. [notes] and [nameOf] as [trackerSessionOffers] takes
/// them.
List<SessionOffer> sessionOffersOf(
  TrackerBook book, {
  required String key,
  required List<String> held,
  required String? folder,
  required List<AgentSession> rows,
  required Iterable<ShellTerminal> terminals,
  TrackerOfferNotes? notes,
  String? Function(TrackerItem item)? nameOf,
}) => trackerSessionOffers(
  listOf: book.list,
  held: held,
  notes: notes,
  heardLive: (item) => trackerHeardLive(item, book.sessions),
  nameOf: nameOf,
  // Its edits of periodic tasks, held or not (task 334).
  editsIn: folder == null ? null : book.list(folder),
  proposed: (holder) => trackerHolderTabs(holder, rows, terminals)?.key == key,
);

/// What [session] waits for the owner's decision on: its own question first,
/// then [offers], in their order.
List<SessionDecision> sessionDecisions(
  AgentSession session,
  List<SessionOffer> offers,
) => [
  ?sessionOwnQuestion(session),
  for (final offer in offers)
    SessionDecision(switch (offer.kind) {
      SessionOfferKind.question => SessionDecisionKind.question,
      SessionOfferKind.finding => SessionDecisionKind.finding,
      SessionOfferKind.acceptance => SessionDecisionKind.acceptance,
      SessionOfferKind.edit => SessionDecisionKind.edit,
    }, offer.item),
];
