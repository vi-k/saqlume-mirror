import '../app/dashboard_section.dart';

/// What the centre of the window can show and Control-Tab goes through: the
/// console of a conversation, by its job, a terminal with no agent, by its
/// id, a tracker item's page, by its tab's path, or a section's page. The
/// pages joined the consoles in task 166: «нужен общий стек и для сессий, и
/// для задач», and «пусть страницы разделов тоже входят» (the owner,
/// 2026-12-07).
///
/// Each on one of its place's tabs, [tab]: «между вкладками на одной
/// странице переключаться по Ctrl-Tab нельзя. надо сделать» (the owner,
/// task 293). Two stops of one place on two tabs are two stops.
sealed class CentreStop {
  const CentreStop({this.tab});

  /// The tab of the place shown: null for the place's own, the console or
  /// the page itself; [conversationTab] for a session's Conversation;
  /// `ProjectPageTab.stop` for a tab of a project's page (task 532);
  /// otherwise the path of a file's or a tracker item's tab, as
  /// `FileTabs.files` holds it.
  final String? tab;

  /// The place, on its own tab.
  CentreStop get place => tab == null ? this : withTab(null);

  /// The same place on [tab].
  CentreStop withTab(String? tab);

  /// Whether [other] is the same place, on whatever tab.
  bool samePlace(CentreStop other) => other.place == place;

  String get _onTab => tab == null ? '' : ' on $tab';
}

/// The tab of a session's Conversation, as [CentreStop.tab] names it: no
/// path of a file, which is absolute, nor of a tracker's tab, which starts
/// `tracker:`.
const conversationTab = 'conversation:';

final class ConsoleStop extends CentreStop {
  const ConsoleStop(this.job, {super.tab});
  final String job;

  @override
  ConsoleStop withTab(String? tab) => ConsoleStop(job, tab: tab);

  @override
  bool operator ==(Object other) =>
      other is ConsoleStop && other.job == job && other.tab == tab;

  @override
  int get hashCode => Object.hash(job, tab);

  @override
  String toString() => 'ConsoleStop($job$_onTab)';
}

final class TerminalStop extends CentreStop {
  const TerminalStop(this.id, {super.tab});
  final String id;

  @override
  TerminalStop withTab(String? tab) => TerminalStop(id, tab: tab);

  @override
  bool operator ==(Object other) =>
      other is TerminalStop && other.id == id && other.tab == tab;

  @override
  int get hashCode => Object.hash(id, tab);

  @override
  String toString() => 'TerminalStop($id$_onTab)';
}

/// The page of a tracker item, by its tab's path (`trackerTabPath`), as
/// `AppController.centreItem` holds it: a task of an epic stands at its
/// epic's page, on the task's tab there.
final class ItemStop extends CentreStop {
  const ItemStop(this.path, {super.tab});
  final String path;

  @override
  ItemStop withTab(String? tab) => ItemStop(path, tab: tab);

  @override
  bool operator ==(Object other) =>
      other is ItemStop && other.path == path && other.tab == tab;

  @override
  int get hashCode => Object.hash(path, tab);

  @override
  String toString() => 'ItemStop($path$_onTab)';
}

/// The page of a project, by its folder as the snapshot writes it, as
/// `AppController.centreProject` holds it (task 41).
final class ProjectStop extends CentreStop {
  const ProjectStop(this.folder, {super.tab});
  final String folder;

  @override
  ProjectStop withTab(String? tab) => ProjectStop(folder, tab: tab);

  @override
  bool operator ==(Object other) =>
      other is ProjectStop && other.folder == folder && other.tab == tab;

  @override
  int get hashCode => Object.hash(folder, tab);

  @override
  String toString() => 'ProjectStop($folder$_onTab)';
}

/// The page of a section: Overview, Incidents, World or Settings.
final class SectionStop extends CentreStop {
  const SectionStop(this.section, {super.tab});
  final DashboardSection section;

  @override
  SectionStop withTab(String? tab) => SectionStop(section, tab: tab);

  @override
  bool operator ==(Object other) =>
      other is SectionStop && other.section == section && other.tab == tab;

  @override
  int get hashCode => Object.hash(section, tab);

  @override
  String toString() => 'SectionStop(${section.name}$_onTab)';
}

/// Control-Tab's order: the stops the centre has shown, the latest first,
/// as ⌘Tab orders the apps. The owner's word of 2026-10-24, «нужно сделать
/// переключение сессий по Ctrl-Tab», and from the form he answered: the
/// recent ones first, the conversations' consoles and the terminals both.
///
/// One press goes back to the stop shown before this one; more presses while
/// Control is held go further back, Shift with them comes forward again, and
/// letting Control go makes the stop it reached the latest. So the order
/// holds still for a round of presses: a stop shown in the middle of one is
/// not the latest until the round ends.
final class RecentStops {
  /// The latest first.
  final _order = <CentreStop>[];

  /// The order a round of presses walks, fixed at its first press; null
  /// between rounds.
  List<CentreStop>? _round;

  /// Where in [_round] the centre stands; -1 for a page, which is in no
  /// round.
  var _at = -1;

  /// The stop the centre showed when the round began, while the window
  /// still has it, in the round or passed by; null over none.
  CentreStop? _began;

  /// Whether a round of presses is on: Control has not been let go since
  /// its first.
  bool get turning => _round != null;

  /// The stops the centre has shown, the latest first; one that closed
  /// stays until [keep] or the next round forgets it.
  List<CentreStop> get order => List.unmodifiable(_order);

  /// The order the round on walks, the stop it began on first; null between
  /// rounds.
  List<CentreStop>? get round =>
      _round == null ? null : List.unmodifiable(_round!);

  /// Where in [round] the centre stands; -1 between rounds and before a
  /// round begun over no stop moves.
  int get at => _at;

  /// The centre shows [stop]: it is the latest. Nothing during a round, nor
  /// for a page.
  void shown(CentreStop? stop) {
    if (_round != null || stop == null) return;
    _order
      ..remove(stop)
      ..insert(0, stop);
  }

  /// One press, [back] with Shift: the stop to show, or null when there is
  /// no other one to go to.
  ///
  /// [open] is what a round walks now, in the order of the window's rows;
  /// [standing], what the window still has, [open] when left out. A stop
  /// that closed is forgotten; one the window has and a round passes by,
  /// a session the owner does not watch for a while, keeps its place in
  /// the order and is only left out of the round (the third review of task
  /// 166). One the centre has never shown comes after all it has shown, in
  /// that order: a console opened and left at once is still on the way
  /// round.
  CentreStop? step({
    required List<CentreStop> open,
    required CentreStop? current,
    List<CentreStop>? standing,
    bool back = false,
  }) {
    final has = standing ?? open;
    keep(has, walked: open, current: current);
    var round = _round;
    if (round == null) {
      round = [
        ..._order.where(open.contains),
        ...open.where((stop) => !_order.contains(stop)),
      ];
      // The round starts where the owner stands, whatever the order says:
      // the stop in front of him is the one a press leaves.
      _at = -1;
      if (current != null && round.remove(current)) {
        round.insert(0, current);
        _at = 0;
      }
      _round = round;
      // Esc goes back where the owner stood, a stop the round passes by
      // too: the round only does not walk it (the fourth review of task
      // 166).
      _began = current != null && has.contains(current) ? current : null;
    }
    final others = _at < 0 ? round.length : round.length - 1;
    if (others < 1) return null;
    _at = switch ((_at, back)) {
      (< 0, false) => 0,
      (< 0, true) => round.length - 1,
      (final at, false) => (at + 1) % round.length,
      (final at, true) => (at - 1 + round.length) % round.length,
    };
    return round[_at];
  }

  /// What the window still has, [standing], and what a round walks of it,
  /// [walked], [standing] when left out: a stop that closed leaves the
  /// order at once, and one no longer walked leaves the round on, which
  /// stays on the stop it stood on, or on [current] when that one left or
  /// it stood on none. Says whether the round changed.
  ///
  /// Not at the next round only: a terminal closed under the list stayed in
  /// the round, and the next Tab stood still on it; a task a session took
  /// and let go while the centre stood elsewhere came back to the round
  /// unshown (the review of task 166).
  bool keep(
    List<CentreStop> standing, {
    List<CentreStop>? walked,
    CentreStop? current,
  }) {
    _order.retainWhere(standing.contains);
    final round = _round;
    if (round == null) return false;
    // Where the round began is forgotten once it closes, not once the round
    // stops walking it: a session unwatched for a moment is still where
    // Esc goes back to (the fourth review of task 166).
    if (_began case final began? when !standing.contains(began)) {
      _began = null;
    }
    final before = round.length;
    final stood = _at < 0 ? null : round[_at];
    round.retainWhere((walked ?? standing).contains);
    // A round on no stop takes the one the centre went to: it may be told
    // of the closing while the centre still shows what closed, and of the
    // centre's move only after (the second review of task 166).
    final here = stood != null && round.contains(stood) ? stood : current;
    final at = here == null ? -1 : round.indexOf(here);
    if (round.length == before && at == _at) return false;
    _at = at;
    return true;
  }

  /// The place of [stop] closed by the owner, with all its tabs: they
  /// leave the order, the round on, which keeps standing on the stop it
  /// stood on, or on none when that was one of them, and Esc no longer
  /// goes back to it. An item's page closed by its cross: task 238,
  /// requirement 9, «Страница вместе с открытыми на ней вкладками уходит из
  /// стека Ctrl-Tab».
  void forget(CentreStop stop) {
    bool gone(CentreStop other) => other.samePlace(stop);
    _order.removeWhere(gone);
    if (_began case final began? when gone(began)) _began = null;
    final round = _round;
    if (round == null) return;
    final stood = _at < 0 ? null : round[_at];
    round.removeWhere(gone);
    _at = stood == null ? -1 : round.indexOf(stood);
  }

  /// The stop [from] is [to] now, a tab gone to another place (task 234,
  /// requirement 7): it keeps its turn in the order and in the round on,
  /// the more recent one's when [to] is there already, and [from] is no
  /// longer either; Esc goes back to [to] where it went to [from].
  void moved(CentreStop from, CentreStop to) {
    if (from == to) return;
    void move(List<CentreStop> stops) {
      final at = stops.indexOf(from);
      if (at < 0) return;
      final there = stops.indexOf(to);
      if (there >= 0 && there < at) {
        stops.removeAt(at);
        return;
      }
      stops[at] = to;
      if (there > at) stops.removeAt(there);
    }

    move(_order);
    if (_began == from) _began = to;
    final round = _round;
    if (round == null) return;
    final stood = _at < 0 ? null : round[_at];
    move(round);
    _at = stood == null ? -1 : round.indexOf(stood == from ? to : stood);
  }

  /// Control let go: the round ends, and the stop the centre shows,
  /// [current], is the latest.
  void settle(CentreStop? current) {
    if (_round == null) return;
    _end();
    shown(current);
  }

  /// Esc over the round: it ends, the order as it was before it, and the
  /// answer is the stop it began on, for the centre to show again; null
  /// when it began over none, or no round is on.
  CentreStop? cancel() {
    if (_round == null) return null;
    final began = _began;
    _end();
    return began;
  }

  void _end() {
    _round = null;
    _began = null;
    _at = -1;
  }
}
