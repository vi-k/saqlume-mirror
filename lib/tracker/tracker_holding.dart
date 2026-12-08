/// What a session's row holds in the trackers, for the questions that take
/// it away to name, and the release of it once the owner removed it (task
/// 193: «предупреждать при удалении сессии, которая держит задачу»).
library;

import 'package:flutter/foundation.dart';

import '../core/model/agent_session.dart';

/// What a tracker item held is: a task, an epic, a release.
enum TrackerHeldKind { task, epic, release }

/// An item of [project]'s tracker a session holds, as a question names it:
/// its kind, number and title — none for a release with no name of its
/// own, which goes by its number — and the name of the stage it stands at,
/// none before its first.
typedef TrackerHeldItem = ({
  String project,
  TrackerHeldKind kind,
  int number,
  String? title,
  String? stage,
});

/// The window's trackers as the panel's questions ask them.
abstract interface class TrackerHolding implements Listenable {
  /// What the session of [row] holds in the trackers the window has read:
  /// leads first (epics, then releases), then tasks, each by number. The
  /// tracker of [row]'s folder is read when it was not, and listeners are
  /// told once it is: a question already up names what it holds then.
  List<TrackerHeldItem> heldBy(AgentSession row);

  /// Lets go of everything the session of [rows] holds: the owner removed
  /// it, and it never comes back. [rows] are the session as the question
  /// saw it and as it stands now: a `/clear` meanwhile gives it another
  /// conversation. Asked of the helper, not of the lists read: one change
  /// for each holder the rows may go by, in the tracker of their folder and
  /// in each the window saw them hold in, so an item taken after the lists
  /// were read, or before the tracker was read at all, goes too.
  Future<void> release(List<AgentSession> rows);
}
