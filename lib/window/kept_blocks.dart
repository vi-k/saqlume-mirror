import 'package:flutter/foundation.dart';

import '../core/model/protocol_values.dart';
import '../panel/block_arrangement.dart';
import 'panel_tab.dart';

/// What the owner left of the panels' blocks, beside where they stand: the
/// blocks of a project as he left them in each project, and the block that
/// stands over the whole height of its side.
///
/// The owner's words of 2026-12-25 (task 521): «бывает тесно. постоянно
/// делаю вручную» and «заодно сделай так, чтобы у каждого проекта было своё
/// состояние блоков ToDo, Git и Explorer». See
/// `docs/records/2026-12-25-tall-block-design.md`.
@immutable
final class KeptBlocks {
  const KeptBlocks({this.projects = const {}, this.left, this.health});

  /// By the project's main checkout, or a place of the centre with none.
  final Map<String, ProjectBlocks> projects;

  /// The tall block of the left side, and of Health: one for the window.
  /// The other tabs' are each project's own ([ProjectBlocks.tall]).
  final CompactBlockKind? left;
  final CompactBlockKind? health;

  ProjectBlocks at(String project) =>
      projects[project] ?? const ProjectBlocks();

  /// The tall block of [tab], or of the left side for null, in [project].
  CompactBlockKind? tallOn(PanelTab? tab, String project) => switch (tab) {
    null => left,
    PanelTab.health => health,
    _ => at(project).tall[tab],
  };

  /// The same with [blocks] kept for [project].
  KeptBlocks withProject(String project, ProjectBlocks blocks) => KeptBlocks(
    projects: Map.unmodifiable({
      for (final MapEntry(:key, :value) in projects.entries)
        if (key != project) key: value,
      if (!blocks.isEmpty) project: blocks,
    }),
    left: left,
    health: health,
  );

  /// The same with [kind] tall on [tab] in [project], or none for null.
  KeptBlocks withTall(PanelTab? tab, String project, CompactBlockKind? kind) =>
      switch (tab) {
        null => KeptBlocks(projects: projects, left: kind, health: health),
        PanelTab.health => KeptBlocks(
          projects: projects,
          left: left,
          health: kind,
        ),
        final tab => withProject(project, at(project).withTall(tab, kind)),
      };

  /// The same with no block tall where it stands no more, by [tabOf], the
  /// tab each stands in: carried away and back a week later, it would come
  /// up tall.
  KeptBlocks standing(PanelTab? Function(CompactBlockKind kind) tabOf) {
    CompactBlockKind? kept(CompactBlockKind? kind, PanelTab? tab) =>
        kind != null && tabOf(kind) == tab ? kind : null;
    var next = KeptBlocks(
      projects: projects,
      left: kept(left, null),
      health: kept(health, PanelTab.health),
    );
    for (final MapEntry(key: project, value: blocks) in projects.entries) {
      for (final MapEntry(key: tab, value: kind) in blocks.tall.entries) {
        if (tabOf(kind) != tab) next = next.withTall(tab, project, null);
      }
    }
    return next;
  }

  Map<String, Object?> toJson() => {
    'left': ?left?.name,
    'health': ?health?.name,
    if (projects.isNotEmpty)
      'projects': {
        for (final MapEntry(key: project, value: blocks) in projects.entries)
          project: blocks.toJson(),
      },
  };

  /// What was written; the blocks and the tabs this build does not know are
  /// left out.
  static KeptBlocks fromJson(Object? value) {
    if (value is! Map) return const KeptBlocks();
    return KeptBlocks(
      left: compactBlockNamed(value['left']),
      health: compactBlockNamed(value['health']),
      projects: Map.unmodifiable({
        if (value['projects'] case final Map stored)
          for (final MapEntry(key: project, value: blocks) in stored.entries)
            if (project is String)
              if (ProjectBlocks.fromJson(blocks) case final read
                  when !read.isEmpty)
                project: read,
      }),
    );
  }
}

/// What the owner changed of a project's blocks while its console, or its
/// page, was in the centre. What he did not change is not here: it stands
/// as it did for every project before each kept its own.
@immutable
final class ProjectBlocks {
  const ProjectBlocks({
    this.folded = const {},
    this.tall = const {},
    this.doneOpen,
    this.waitingOnly,
  });

  /// Whether a block stands folded, by the blocks he folded or opened here.
  final Map<CompactBlockKind, bool> folded;

  /// The tall block of each tab.
  final Map<PanelTab, CompactBlockKind> tall;

  /// Whether «Done (N)» of the task file is open.
  final bool? doneOpen;

  /// Whether In progress keeps only those waiting for the owner.
  final bool? waitingOnly;

  bool get isEmpty =>
      folded.isEmpty && tall.isEmpty && doneOpen == null && waitingOnly == null;

  ProjectBlocks withFolded(CompactBlockKind kind, {required bool folded}) =>
      _with(folded: Map.unmodifiable({...this.folded, kind: folded}));

  ProjectBlocks withTall(PanelTab tab, CompactBlockKind? kind) => _with(
    tall: Map.unmodifiable({
      for (final MapEntry(:key, :value) in tall.entries)
        if (key != tab) key: value,
      tab: ?kind,
    }),
  );

  ProjectBlocks withDoneOpen(bool open) => _with(doneOpen: open);

  ProjectBlocks withWaitingOnly(bool only) => _with(waitingOnly: only);

  ProjectBlocks _with({
    Map<CompactBlockKind, bool>? folded,
    Map<PanelTab, CompactBlockKind>? tall,
    bool? doneOpen,
    bool? waitingOnly,
  }) => ProjectBlocks(
    folded: folded ?? this.folded,
    tall: tall ?? this.tall,
    doneOpen: doneOpen ?? this.doneOpen,
    waitingOnly: waitingOnly ?? this.waitingOnly,
  );

  Map<String, Object?> toJson() => {
    if (folded.isNotEmpty)
      'folded': {
        for (final MapEntry(key: kind, value: folded) in folded.entries)
          kind.name: folded,
      },
    if (tall.isNotEmpty)
      'tall': {
        for (final MapEntry(key: tab, value: kind) in tall.entries)
          tab.name: kind.name,
      },
    'done_open': ?doneOpen,
    'waiting_only': ?waitingOnly,
  };

  static ProjectBlocks fromJson(Object? value) {
    if (value is! Map) return const ProjectBlocks();
    return ProjectBlocks(
      folded: Map.unmodifiable({
        if (value['folded'] case final Map stored)
          for (final MapEntry(key: name, value: folded) in stored.entries)
            if (folded is bool) ?compactBlockNamed(name): folded,
      }),
      tall: Map.unmodifiable({
        if (value['tall'] case final Map stored)
          for (final MapEntry(key: name, value: block) in stored.entries)
            ?enumFromWireName(name, PanelTab.values): ?compactBlockNamed(block),
      }),
      doneOpen: _boolean(value['done_open']),
      waitingOnly: _boolean(value['waiting_only']),
    );
  }

  static bool? _boolean(Object? value) => value is bool ? value : null;
}
