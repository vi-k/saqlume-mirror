import 'package:flutter/foundation.dart';

import '../console/offers_place.dart';
import '../core/model/conversation.dart' show HistoryFilter;
import '../core/model/held_view.dart';
import '../tracker/tracker_filter.dart' show TrackerEpicGroup;
import '../tracker/tracker_model.dart'
    show TrackerNumber, TrackerRef, TrackerRoutineKey;
import '../tracker/tracker_session_offers.dart' show SessionOfferKey;
import 'file_tabs.dart' show isFileTabsKey;
import 'history_drawer_place.dart';

/// History of one row as the owner left it (`WindowLayout.sessionPanes`):
/// its tab shown or not, and its filter. A filter of none is the one
/// History starts with. A build before «убери Беседу из Консоли» (the
/// owner, 2026-12-04) kept the drawer under the console here as well, open
/// or not, its share, its lines, the summary alone and put away from over
/// the whole agent: read as nothing.
///
/// And how the tasks the row's session holds are drawn at the top of its
/// Conversation ([heldView], task 237): as the tab and the filter, kept for
/// the row, over a restart too. None, the owner has not turned it, and what
/// the session holds says the view (the centre's `_SessionHeld`, task 539): so
/// either view turned to is written.
///
/// And how the offers under its Conversation's prompt were left
/// ([offersOpen], [offersShown], task 219): open or folded, and the offer
/// whose tab was shown. A new session's are folded, and so is a layout
/// written before them. And the offer the owner chose, gone for a moment
/// while another stands in for it, with its stage ([offersChosen],
/// [offersChosenStage], task 283).
///
/// And how high the plates over its Conversation may stand
/// ([headerLines], task 629).
@immutable
final class SessionPanes {
  const SessionPanes({
    this.historyFilter,
    this.historyFull,
    this.heldView,
    this.headerLines,
    this.epicsShown = const {},
    this.workingFolded = const {},
    this.doneFolded = false,
    this.leftProjects = const {},
    this.offersOpen = false,
    this.offersShown,
    this.offersChosen,
    this.offersChosenStage,
  });

  final HistoryFilter? historyFilter;

  /// History's tab shown ([HistoryDrawerPlace.full]), as the owner turned it;
  /// none, they never did, and the setting says it ([SessionOpening], task
  /// 565). A build before it wrote only the tab shown: a console they went
  /// back to there reads as never turned.
  final bool? historyFull;

  /// The view of the tasks held at the top of the Conversation, as
  /// the owner turned it (`WindowLayout.heldViewOf`); none, not turned.
  final HeldView? heldView;

  /// The most the plates at the top of the Conversation take, in rows of
  /// the console's type, as the owner dragged the line under them
  /// (`WindowLayout.headerLinesOf`), whatever the window's height: as the
  /// bottom terminal keeps its own (`BottomPlace.lines`). None, not
  /// dragged: as high as they need, half of the Conversation at most.
  final int? headerLines;

  /// The epics at the top of the Conversation whose group is open, by the
  /// group, each by its tab's path ([trackerTabPath]): a session may hold
  /// epics of two projects of one number. The open ones, not the folded ones
  /// a project's page keeps: here a group is folded until the owner opens
  /// it, «только разделы по умолчанию свернуты» (2026-12-26, task 567).
  /// Those at work are open until folded: [workingFolded].
  final Map<TrackerEpicGroup, Set<String>> epicsShown;

  /// The epics there whose tasks at work ([TrackerEpicGroup.working]) are
  /// folded, by their tabs' paths: open till the owner folds them, for what
  /// goes on is not to be hidden unasked.
  final Set<String> workingFolded;

  /// Whether what the session closed is folded at the foot of the board: open
  /// till the owner folds it, «в Беседе выполненные сразу раскрыты»
  /// (2026-12-26, task 567).
  final bool doneFolded;

  /// The projects whose items the session held once and holds no more, or
  /// where the tracker names it as the holder of an item closed, by their
  /// folders: their trackers are read after a restart for what it closed
  /// there, with no session at work in them (`TrackerHeldTabs`).
  final Set<String> leftProjects;

  /// Whether the offers under the Conversation's prompt are open
  /// (`WindowLayout.offersOf`).
  final bool offersOpen;

  /// The offer whose tab they showed; none, the first.
  final SessionOfferKey? offersShown;

  /// The offer the owner chose, gone from the list while [offersShown]
  /// stands in for it ([OffersPlace.chosen]), and the stage of an
  /// acceptance chosen ([OffersPlace.chosenStage]).
  final SessionOfferKey? offersChosen;
  final String? offersChosenStage;

  /// As a row with none of its own: nothing worth keeping.
  bool get isDefault =>
      historyFilter == null &&
      historyFull == null &&
      heldView == null &&
      headerLines == null &&
      epicsShown.isEmpty &&
      workingFolded.isEmpty &&
      !doneFolded &&
      leftProjects.isEmpty &&
      !offersOpen &&
      offersShown == null &&
      offersChosen == null &&
      offersChosenStage == null;

  SessionPanes copyWith({
    HistoryFilter? historyFilter,
    bool? historyFull,
    HeldView? heldView,
    Map<TrackerEpicGroup, Set<String>>? epicsShown,
    Set<String>? workingFolded,
    bool? doneFolded,
    Set<String>? leftProjects,
  }) => SessionPanes(
    historyFilter: historyFilter ?? this.historyFilter,
    historyFull: historyFull ?? this.historyFull,
    heldView: heldView ?? this.heldView,
    headerLines: headerLines,
    epicsShown: epicsShown ?? this.epicsShown,
    workingFolded: workingFolded ?? this.workingFolded,
    doneFolded: doneFolded ?? this.doneFolded,
    leftProjects: leftProjects ?? this.leftProjects,
    offersOpen: offersOpen,
    offersShown: offersShown,
    offersChosen: offersChosen,
    offersChosenStage: offersChosenStage,
  );

  /// [lines] as the most the plates take; none, as high as they need again.
  SessionPanes withHeaderLines(int? lines) => SessionPanes(
    historyFilter: historyFilter,
    historyFull: historyFull,
    heldView: heldView,
    headerLines: lines,
    epicsShown: epicsShown,
    workingFolded: workingFolded,
    doneFolded: doneFolded,
    leftProjects: leftProjects,
    offersOpen: offersOpen,
    offersShown: offersShown,
    offersChosen: offersChosen,
    offersChosenStage: offersChosenStage,
  );

  /// Whether [group] of the epic of [path] is open.
  bool isEpicShown(TrackerEpicGroup group, String path) =>
      group == TrackerEpicGroup.working
      ? !workingFolded.contains(path)
      : epicsShown[group]?.contains(path) ?? false;

  /// [group] of the epic of [path] open, or folded again.
  SessionPanes withEpicShown(
    TrackerEpicGroup group,
    String path, {
    required bool shown,
  }) {
    if (group == TrackerEpicGroup.working) {
      return copyWith(
        workingFolded: Set.unmodifiable({
          for (final each in workingFolded)
            if (each != path) each,
          if (!shown) path,
        }),
      );
    }
    final paths = {
      for (final each in epicsShown[group] ?? const <String>{})
        if (each != path) each,
      if (shown) path,
    };
    return copyWith(
      epicsShown: Map.unmodifiable({
        for (final MapEntry(:key, :value) in epicsShown.entries)
          if (key != group) key: value,
        if (paths.isNotEmpty) group: Set<String>.unmodifiable(paths),
      }),
    );
  }

  Map<String, Object?> toJson() => {
    'history_filter': ?historyFilter?.name,
    'history_full': ?historyFull,
    'held_view': ?heldView?.name,
    'header_lines': ?headerLines,
    if (epicsShown.isNotEmpty)
      'epics_shown': {
        for (final group in TrackerEpicGroup.values)
          if (epicsShown[group] case final paths?)
            group.name: [...paths]..sort(),
      },
    if (workingFolded.isNotEmpty) 'working_folded': [...workingFolded]..sort(),
    if (doneFolded) 'done_folded': true,
    if (leftProjects.isNotEmpty) 'left_projects': [...leftProjects]..sort(),
    if (offersOpen) 'offers_open': true,
    if (offersShown case final shown?)
      'offers_shown': {
        'project': shown.project,
        ..._offerItemJson(shown.item),
        'offer': shown.offer,
      },
    if (offersChosen case final chosen?)
      'offers_chosen': {
        'project': chosen.project,
        ..._offerItemJson(chosen.item),
        'offer': chosen.offer,
        'stage': ?offersChosenStage,
      },
  };

  /// An offer's item as the file writes it: `item`, a number, or a
  /// routine's `routine`, its key (task 426).
  static Map<String, Object> _offerItemJson(TrackerRef item) => switch (item) {
    TrackerNumber(:final value) => {'item': value},
    TrackerRoutineKey(:final value) => {'routine': value},
  };

  static SessionOfferKey? _offerKeyOf(Object? value) => switch (value) {
    {
      'project': final String project,
      'routine': final String key,
      'offer': final int offer,
    } =>
      (project: project, item: TrackerRoutineKey(key), offer: offer),
    {
      'project': final String project,
      'item': final int item,
      'offer': final int offer,
    } =>
      (project: project, item: TrackerNumber(item), offer: offer),
    _ => null,
  };

  /// What was written; a filter or a view this build does not know is
  /// none: «Сводка», of a build before 2026-11-28, too.
  static SessionPanes fromJson(Map<Object?, Object?> value) {
    final filter = value['history_filter'];
    final view = value['held_view'];
    return SessionPanes(
      historyFilter: HistoryFilter.values
          .where((known) => known.name == filter)
          .firstOrNull,
      historyFull: switch (value['history_full']) {
        final bool full => full,
        _ => null,
      },
      heldView: HeldView.values
          .where((known) => known.name == view)
          .firstOrNull,
      headerLines: switch (value['header_lines']) {
        final int lines when lines > 0 => lines,
        _ => null,
      },
      epicsShown: Map.unmodifiable({
        if (value['epics_shown'] case final Map stored)
          for (final group in TrackerEpicGroup.values)
            if (group != TrackerEpicGroup.working)
              if (stored[group.name] case final List paths)
                if ({...paths.whereType<String>()} case final kept
                    when kept.isNotEmpty)
                  group: Set<String>.unmodifiable(kept),
      }),
      workingFolded: Set.unmodifiable({
        if (value['working_folded'] case final List stored)
          ...stored.whereType<String>(),
      }),
      doneFolded: value['done_folded'] == true,
      leftProjects: Set.unmodifiable({
        if (value['left_projects'] case final List stored)
          ...stored.whereType<String>(),
      }),
      offersOpen: value['offers_open'] == true,
      offersShown: _offerKeyOf(value['offers_shown']),
      offersChosen: _offerKeyOf(value['offers_chosen']),
      offersChosenStage: switch (value['offers_chosen']) {
        {'stage': final String stage} => stage,
        _ => null,
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SessionPanes &&
      other.historyFilter == historyFilter &&
      other.historyFull == historyFull &&
      other.heldView == heldView &&
      other.headerLines == headerLines &&
      other.epicsShown.length == epicsShown.length &&
      epicsShown.entries.every(
        (entry) => setEquals(other.epicsShown[entry.key], entry.value),
      ) &&
      setEquals(other.workingFolded, workingFolded) &&
      other.doneFolded == doneFolded &&
      setEquals(other.leftProjects, leftProjects) &&
      other.offersOpen == offersOpen &&
      other.offersShown == offersShown &&
      other.offersChosen == offersChosen &&
      other.offersChosenStage == offersChosenStage;

  @override
  int get hashCode => Object.hash(
    historyFilter,
    historyFull,
    heldView,
    headerLines,
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in epicsShown.entries)
        Object.hash(key, Object.hashAllUnordered(value)),
    ]),
    Object.hashAllUnordered(workingFolded),
    doneFolded,
    Object.hashAllUnordered(leftProjects),
    offersOpen,
    offersShown,
    offersChosen,
    offersChosenStage,
  );

  @override
  String toString() =>
      'SessionPanes(history: $historyFilter, full: $historyFull, '
      'held: $heldView, header: $headerLines, epics: $epicsShown, '
      'working folded: $workingFolded, '
      'done folded: $doneFolded, left: $leftProjects, '
      'offers open: $offersOpen, shown: $offersShown, '
      'chosen: $offersChosen $offersChosenStage)';
}

/// The stored panes this build can read: a key of [isFileTabsKey]'s shape;
/// a row left as one with none is dropped.
Map<String, SessionPanes> sessionPanesFromJson(Object? value) {
  if (value is! Map) return const {};
  return Map.unmodifiable({
    for (final MapEntry(:key, value: stored) in value.entries)
      if (key is String && isFileTabsKey(key) && stored is Map)
        if (SessionPanes.fromJson(stored) case final panes
            when !panes.isDefault)
          key: panes,
  });
}
