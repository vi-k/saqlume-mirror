import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'held_view.dart';
import 'shortcut.dart';

/// The numbers the window lives by that the settings file may change
/// (task 564), each with the key of its setting, what it is until then, and
/// how far it may go.
///
/// The helper's side is `SettingCatalog.ofWindowValues`; one fixture holds
/// the two together. The helper sends only what is not at the default.
enum WindowNumber {
  consoleFontSize('console.font_size', 13, 8, 32),
  scrollback('console.scrollback', 10000, 1000, 100000),
  historyCommands('console.history_commands', 10000, 100, 100000),
  consolesKept('console.kept_open', 10, 3, 30),
  draftsKept('conversation.drafts_kept', 30, 1, 365, Duration(days: 1)),
  picturesKept('conversation.pictures_kept', 1, 1, 30, Duration(days: 1)),

  tipWait('pointer.tip_wait', 600, 0, 3000, Duration(milliseconds: 1)),
  cardWait('pointer.card_wait', 250, 0, 3000, Duration(milliseconds: 1)),
  cardLinger('pointer.card_linger', 150, 100, 3000, Duration(milliseconds: 1)),
  tabWait('pointer.tab_wait', 600, 200, 3000, Duration(milliseconds: 1)),

  limitsEvery('limits.every', 14, 5, 240, Duration(minutes: 1)),
  limitsOnReturn('limits.on_return', 5, 1, 240, Duration(minutes: 1)),
  limitsDimAfter('limits.dim_after', 60, 10, 10080, Duration(minutes: 1)),
  limitsGoneAfter('limits.gone_after', 1440, 60, 43200, Duration(minutes: 1)),

  fontSize('window.font_size', 13, 11, 18),
  leftLeast('window.left_least', 220, 160, 900),
  leftMost('window.left_most', 480, 160, 900),
  rightLeast('window.right_least', 260, 200, 1000),
  rightMost('window.right_most', 560, 200, 1000),
  centreLeast('window.centre_least', 480, 320, 900),
  heightLeast('window.height_least', 480, 320, 900),

  chartsSpan('panel.charts_span', 1, 1, 168, Duration(hours: 1)),
  changedFiles('panel.changed_files', 50, 10, 500),
  treeRows('panel.tree_rows', 200, 50, 2000),
  commitLines('panel.commit_lines', 14, 3, 60),
  leaseRows('panel.lease_rows', 5, 1, 30),
  worktreeFreshFor('worktrees.fresh_for', 60, 10, 43200, Duration(minutes: 1)),
  searchLimit('files.search_limit', 50000, 1000, 500000),
  textLimit('changes.text_limit', 8, 1, 64),
  recentLaunches('launch.recent', 10, 1, 50),
  deviceStartWait('devices.start_wait', 90, 30, 600, Duration(seconds: 1)),

  overdueAfter('routines.overdue_after', 5, 1, 1440, Duration(minutes: 1)),
  overdueAlert('routines.overdue_alert', 30, 1, 1440, Duration(minutes: 1)),
  unsavedAfter('tracker.unsaved_after', 24, 1, 720, Duration(hours: 1)),
  closedShown('tracker.closed_shown', 24, 1, 720, Duration(hours: 1)),
  trackerDraftsKept('tracker.drafts_kept', 30, 1, 365, Duration(days: 1)),

  removalWait('sessions.removal_wait', 30, 10, 600, Duration(seconds: 1)),
  codexPromptWait(
    'sessions.codex_prompt_wait',
    60,
    10,
    600,
    Duration(seconds: 1),
  ),
  asksOfSession('agents.asks_of_session', 3, 1, 10),
  asksOfAll('agents.asks_of_all', 12, 1, 40),
  commandsKept('agents.commands_kept', 50, 20, 500),
  agentPicturesKept('agents.pictures_kept', 20, 1, 500),
  pictureWait('agents.picture_wait', 120, 30, 150, Duration(seconds: 1));

  const WindowNumber(
    this.key,
    this.byDefault,
    this.least,
    this.most, [
    this.unit,
  ]);

  final String key;
  final int byDefault;
  final int least;
  final int most;

  /// What one of it is, for a stretch of time.
  final Duration? unit;
}

/// The stretches the tracker's analytics may open with, by the settings
/// file's words.
enum AnalyticsPeriod {
  week('7_days'),
  month('30_days'),
  all('all');

  const AnalyticsPeriod(this.word);

  final String word;

  static const key = 'tracker.analytics_period';
  static const byDefault = month;
}

/// How close the rows and blocks of the window stand, by the settings file's
/// words (task 565).
enum WindowDensity {
  tight,
  usual,
  roomy;

  static const key = 'window.density';
  static const byDefault = usual;
}

/// What a session the owner did not switch shows in the centre, by the
/// settings file's words (task 565).
enum SessionOpening {
  console,
  conversation;

  static const key = 'sessions.open_on';
  static const byDefault = console;
}

/// The values in force: those the helper said, and the default for every
/// other, for one of another kind and for one outside its limits.
@immutable
final class WindowValues {
  const WindowValues([this._said = const {}]);

  /// The defaults, for a service nobody gave the values in force.
  static WindowValues defaults() => const WindowValues();

  /// What the helper sent, or the window kept; null for neither.
  static WindowValues? fromJson(Object? json) => switch (json) {
    final Map<String, Object?> said => WindowValues(
      Map.unmodifiable({
        for (final MapEntry(:key, :value) in said.entries)
          if (value is int || value is String) key: value,
      }),
    ),
    _ => null,
  };

  final Map<String, Object?> _said;

  int operator [](WindowNumber number) => switch (_said[number.key]) {
    final int said when said >= number.least && said <= number.most => said,
    _ => number.byDefault,
  };

  /// [number], one with a unit, as the stretch of time it is.
  Duration time(WindowNumber number) => number.unit! * this[number];

  AnalyticsPeriod get analyticsPeriod => AnalyticsPeriod.values.firstWhere(
    (period) => period.word == _said[AnalyticsPeriod.key],
    orElse: () => AnalyticsPeriod.byDefault,
  );

  WindowDensity get density =>
      WindowDensity.values.asNameMap()[_said[WindowDensity.key]] ??
      WindowDensity.byDefault;

  SessionOpening get sessionOpening =>
      SessionOpening.values.asNameMap()[_said[SessionOpening.key]] ??
      SessionOpening.byDefault;

  /// The view the tasks start with at the top of a Conversation, with an epic
  /// or a release among them ([epic]) or none.
  HeldView conversationView({required bool epic}) =>
      _viewIn(epic ? HeldPlace.conversationEpic : HeldPlace.conversationTasks);

  /// The view the tasks start with on «In progress» of a project's page.
  HeldView get workingView => _viewIn(HeldPlace.inProgress);

  /// The view the tasks start with on an epic's page.
  HeldView get epicView => _viewIn(HeldPlace.epic);

  HeldView _viewIn(HeldPlace place) =>
      HeldView.values.asNameMap()[_said[place.key]] ?? place.byDefault;

  /// The shortcut of [action]; null where the owner left it none.
  Shortcut? keys(WindowAction action) => switch (_said[action.key]) {
    '' => null,
    final String said => Shortcut.parse(said) ?? action.byDefault,
    _ => action.byDefault,
  };

  Map<String, Object?> toJson() => _said;

  bool get isEmpty => _said.isEmpty;

  static WindowValues of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WindowValuesScope>()?.values ??
      const WindowValues();

  /// [of] for one moment, such as a press or a timer: no rebuild follows.
  static WindowValues now(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WindowValuesScope>()?.values ??
      const WindowValues();

  @override
  bool operator ==(Object other) =>
      other is WindowValues && mapEquals(other._said, _said);

  @override
  int get hashCode => Object.hashAllUnordered(
    _said.entries.map((entry) => Object.hash(entry.key, entry.value)),
  );
}

/// The values over the whole window. With none above, as in a case of one
/// widget, they are the defaults.
class WindowValuesScope extends InheritedWidget {
  const WindowValuesScope({
    super.key,
    required this.values,
    required super.child,
  });

  final WindowValues values;

  @override
  bool updateShouldNotify(WindowValuesScope old) => old.values != values;
}
