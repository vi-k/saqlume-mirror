import 'package:flutter/foundation.dart';

import '../core/model/held_view.dart';
import '../core/model/window_values.dart';
import '../tracker/tracker_filter.dart' show TrackerEpicGroup;

/// The tabs of a project's page (task 532), in the bar's order: the project
/// itself, its tasks in progress, the analytics of its tracker.
enum ProjectPageTab {
  project(null),
  working('project-tab:working'),
  analytics('project-tab:analytics');

  const ProjectPageTab(this.stop);

  /// The tab as `CentreStop.tab` names it: none for the page's own; no path
  /// of a file, which is absolute.
  final String? stop;

  /// The tab a stop on [stop] shows; none for a file's or an item's.
  static ProjectPageTab? ofStop(String? stop) =>
      values.where((tab) => tab.stop == stop).firstOrNull;
}

/// How the owner left the page of one project (`WindowLayout.projectPages`,
/// task 532): the tab shown and, on «In progress», how its tasks stand.
@immutable
final class ProjectPageLayout {
  const ProjectPageLayout({
    this.tab = ProjectPageTab.project,
    this.workingView,
    this.epicViews = const {},
    this.folded = const {},
    this.doneFolded = false,
  });

  /// The tab shown. Kept while the project has no tracker, whose page has
  /// the first tab alone: with a tracker again, it is shown again.
  final ProjectPageTab tab;

  /// How every task on «In progress» stands, as the owner chose by its tabs;
  /// null, not chosen, for as the settings have it ([workingViewIn]).
  final HeldView? workingView;

  /// The same on the pages of the epics, by their numbers: each keeps its own
  /// («давай у эпиков запоминать для каждого», 2026-12-29), and one not here
  /// stands as the settings have it ([epicViewIn]).
  final Map<int, HeldView> epicViews;

  /// The view in force on «In progress».
  HeldView workingViewIn(WindowValues values) =>
      workingView ?? values.workingView;

  /// The view in force on the page of the epic [epic].
  HeldView epicViewIn(WindowValues values, int epic) =>
      epicViews[epic] ?? values.epicView;

  /// The numbers of the epics whose group is folded, by the group. The
  /// folded ones, not the shown ones the blocks keep
  /// (`WindowLayout.trackerGroupsShown`): here a group is open until the
  /// owner folds it, «по умолчанию разделы раскрыты» (2026-12-26).
  final Map<TrackerEpicGroup, Set<int>> folded;

  /// Whether «Done» at the foot of «In progress» is folded.
  final bool doneFolded;

  /// Whether nothing here is the owner's: such a page is not written.
  bool get isDefault => this == const ProjectPageLayout();

  /// Whether [group] of the epic [epic] is folded.
  bool isFolded(TrackerEpicGroup group, int epic) =>
      folded[group]?.contains(epic) ?? false;

  ProjectPageLayout copyWith({
    ProjectPageTab? tab,
    HeldView? workingView,
    Map<int, HeldView>? epicViews,
    Map<TrackerEpicGroup, Set<int>>? folded,
    bool? doneFolded,
  }) => ProjectPageLayout(
    tab: tab ?? this.tab,
    workingView: workingView ?? this.workingView,
    epicViews: epicViews ?? this.epicViews,
    folded: folded ?? this.folded,
    doneFolded: doneFolded ?? this.doneFolded,
  );

  /// [view] chosen on the page of the epic [epic].
  ProjectPageLayout withEpicView(int epic, HeldView view) =>
      copyWith(epicViews: Map.unmodifiable({...epicViews, epic: view}));

  /// The [group] of the epic [epic] folded, or shown again.
  ProjectPageLayout withFolded(
    TrackerEpicGroup group,
    int epic, {
    required bool folded,
  }) {
    if (isFolded(group, epic) == folded) return this;
    final epics = {
      for (final number in this.folded[group] ?? const <int>{})
        if (number != epic) number,
      if (folded) epic,
    };
    return copyWith(
      folded: Map.unmodifiable({
        for (final MapEntry(:key, :value) in this.folded.entries)
          if (key != group) key: value,
        if (epics.isNotEmpty) group: Set<int>.unmodifiable(epics),
      }),
    );
  }

  Map<String, Object?> toJson() => {
    if (tab != ProjectPageTab.project) 'tab': tab.name,
    'working_view': ?workingView?.name,
    if (epicViews.isNotEmpty)
      'epic_views': {
        for (final epic in [...epicViews.keys]..sort())
          '$epic': epicViews[epic]!.name,
      },
    if (folded.isNotEmpty)
      'folded': {
        for (final group in TrackerEpicGroup.values)
          if (folded[group] case final epics?) group.name: [...epics]..sort(),
      },
    if (doneFolded) 'done_folded': true,
  };

  /// What was written; a word this build does not know is read as none.
  ///
  /// Before task 619 one `view` stood for «In progress» and every epic,
  /// `full` the only one written: it is the owner's choice on «In progress».
  /// No epic takes it, as the settings would then say nothing of any epic of
  /// the project.
  static ProjectPageLayout fromJson(Object? value) {
    if (value is! Map) return const ProjectPageLayout();
    final views = HeldView.values.asNameMap();
    return ProjectPageLayout(
      tab:
          ProjectPageTab.values.asNameMap()[value['tab']] ??
          ProjectPageTab.project,
      workingView:
          views[value['working_view']] ??
          (value['view'] == HeldView.full.name ? HeldView.full : null),
      epicViews: Map.unmodifiable({
        if (value['epic_views'] case final Map stored)
          for (final MapEntry(:key, value: name) in stored.entries)
            if ((int.tryParse('$key'), views[name]) case (
              final epic?,
              final view?,
            ))
              epic: view,
      }),
      folded: Map.unmodifiable({
        if (value['folded'] case final Map stored)
          for (final group in TrackerEpicGroup.values)
            if (stored[group.name] case final List epics)
              if ({...epics.whereType<int>()} case final kept
                  when kept.isNotEmpty)
                group: Set<int>.unmodifiable(kept),
      }),
      doneFolded: value['done_folded'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ProjectPageLayout &&
      other.tab == tab &&
      other.workingView == workingView &&
      mapEquals(other.epicViews, epicViews) &&
      other.doneFolded == doneFolded &&
      other.folded.length == folded.length &&
      folded.entries.every(
        (entry) => setEquals(other.folded[entry.key], entry.value),
      );

  @override
  int get hashCode => Object.hash(
    tab,
    workingView,
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in epicViews.entries)
        Object.hash(key, value),
    ]),
    doneFolded,
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in folded.entries)
        Object.hash(key, Object.hashAllUnordered(value)),
    ]),
  );

  @override
  String toString() =>
      'ProjectPageLayout(tab: $tab, workingView: $workingView, '
      'epicViews: $epicViews, folded: $folded, doneFolded: $doneFolded)';
}
