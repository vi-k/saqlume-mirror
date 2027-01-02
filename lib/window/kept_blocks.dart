import 'package:flutter/foundation.dart';

import '../panel/block_arrangement.dart';
import 'panel_tab.dart';

/// Whether each block stands folded on each panel, the left side as null: only
/// those the owner folded or opened there, by a press or by the panel's menu.
typedef PanelFolds = Map<SidePanel?, Map<CompactBlockKind, bool>>;

/// [folds] with [kind] on [panel] folded or open, or untouched for null.
PanelFolds _foldOn(
  PanelFolds folds,
  SidePanel? panel,
  CompactBlockKind kind, {
  required bool? folded,
}) {
  final its = {
    for (final MapEntry(:key, :value) in (folds[panel] ?? const {}).entries)
      if (key != kind) key: value,
    kind: ?folded,
  };
  return Map.unmodifiable({
    for (final MapEntry(:key, :value) in folds.entries)
      if (key != panel) key: value,
    if (its.isNotEmpty) panel: Map<CompactBlockKind, bool>.unmodifiable(its),
  });
}

PanelFolds _withoutFoldsOf(PanelFolds folds, OwnPanel panel) =>
    Map.unmodifiable({
      for (final MapEntry(:key, :value) in folds.entries)
        if (key != panel) key: value,
    });

Map<String, Object?> _foldsJson(PanelFolds folds) => {
  for (final MapEntry(key: panel, value: its) in folds.entries)
    panelId(panel): {
      for (final MapEntry(key: kind, value: folded) in its.entries)
        kind.name: folded,
    },
};

Map<CompactBlockKind, bool> _foldedFromJson(Object? value) => Map.unmodifiable({
  if (value is Map)
    for (final MapEntry(key: name, value: folded) in value.entries)
      if (folded is bool) ?compactBlockNamed(name): folded,
});

PanelFolds _foldsFromJson(Object? value) => Map.unmodifiable({
  if (value is Map)
    for (final MapEntry(key: id, value: stored) in value.entries)
      if (panelOfId(id) case (:final panel))
        if (_foldedFromJson(stored) case final its when its.isNotEmpty)
          panel: its,
});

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
  const KeptBlocks({
    this.projects = const {},
    this.folds = const {},
    this.left,
    this.health,
  });

  /// By the project's main checkout, or a place of the centre with none.
  final Map<String, ProjectBlocks> projects;

  /// The folds of every project (task 662): of a block of the machine as the
  /// owner folded it, and of a block of a project as the panel's menu put it
  /// there, open, for the projects he has not touched it in.
  final PanelFolds folds;

  /// The tall block of the left side, and of Health: one for the window.
  /// The other tabs' are each project's own ([ProjectBlocks.tall]).
  final CompactBlockKind? left;
  final CompactBlockKind? health;

  ProjectBlocks at(String project) =>
      projects[project] ?? const ProjectBlocks();

  /// The tall block of [tab], or of the left side for null, in [project].
  CompactBlockKind? tallOn(SidePanel? tab, String project) => switch (tab) {
    null => left,
    PanelTab.health => health,
    _ => at(project).tall[tab],
  };

  /// The same with [blocks] kept for [project].
  KeptBlocks withProject(String project, ProjectBlocks blocks) => _with(
    projects: {
      for (final MapEntry(:key, :value) in projects.entries)
        if (key != project) key: value,
      if (!blocks.isEmpty) project: blocks,
    },
  );

  KeptBlocks _with({Map<String, ProjectBlocks>? projects, PanelFolds? folds}) =>
      KeptBlocks(
        projects: projects == null
            ? this.projects
            : Map.unmodifiable({
                for (final MapEntry(:key, :value) in projects.entries)
                  if (!value.isEmpty) key: value,
              }),
        folds: folds ?? this.folds,
        left: left,
        health: health,
      );

  /// Whether the owner left [kind] folded on [panel] in [project], for a block
  /// of a project ([blockOfProject]), or in every one; null while nobody
  /// touched it, there or, before task 662, on any panel.
  bool? foldedOn(SidePanel? panel, String project, CompactBlockKind kind) {
    final everywhere = folds[panel]?[kind];
    if (!blockOfProject(kind)) return everywhere;
    final its = at(project);
    return its.folds[panel]?[kind] ?? everywhere ?? its.folded[kind];
  }

  /// The same with [kind] on [panel] folded or opened by a press in [project].
  KeptBlocks withFolded(
    SidePanel? panel,
    String project,
    CompactBlockKind kind, {
    required bool folded,
  }) => blockOfProject(kind)
      ? withProject(project, at(project)._withFold(panel, kind, folded: folded))
      : _with(folds: _foldOn(folds, panel, kind, folded: folded));

  /// The same with [kind] on [panel] as if nobody had touched it there, or
  /// [folded] for every project.
  KeptBlocks withFoldCleared(
    SidePanel? panel,
    CompactBlockKind kind, {
    bool? folded,
  }) => _with(
    projects: {
      for (final MapEntry(key: project, value: blocks) in projects.entries)
        project: blocks._withFold(panel, kind, folded: null),
    },
    folds: _foldOn(folds, panel, kind, folded: folded),
  );

  /// The same with the folds of [kind] on [from] taken to the panel [to], what
  /// nobody touched there untouched here; [stays], on [from] too.
  KeptBlocks withFoldCarried(
    CompactBlockKind kind, {
    required SidePanel? from,
    required SidePanel? to,
    bool stays = false,
  }) {
    if (from == to) return this;
    PanelFolds carried(PanelFolds folds) {
      final there = _foldOn(folds, to, kind, folded: folds[from]?[kind]);
      return stays ? there : _foldOn(there, from, kind, folded: null);
    }

    return _with(
      projects: {
        for (final MapEntry(key: project, value: blocks) in projects.entries)
          project: blocks._with(folds: carried(blocks.folds)),
      },
      folds: carried(folds),
    );
  }

  /// The same with nothing kept of [panel], which the owner deleted.
  KeptBlocks withoutPanel(OwnPanel panel) => _with(
    projects: {
      for (final MapEntry(key: project, value: blocks) in projects.entries)
        project: blocks._withoutPanel(panel),
    },
    folds: _withoutFoldsOf(folds, panel),
  );

  /// The same with [kind] tall on [tab] in [project], or none for null.
  KeptBlocks withTall(SidePanel? tab, String project, CompactBlockKind? kind) =>
      switch (tab) {
        null => KeptBlocks(
          projects: projects,
          folds: folds,
          left: kind,
          health: health,
        ),
        PanelTab.health => KeptBlocks(
          projects: projects,
          folds: folds,
          left: left,
          health: kind,
        ),
        final tab => withProject(project, at(project).withTall(tab, kind)),
      };

  /// The same with no block tall where it stands no more, by [stands],
  /// whether it does in a tab, or on the left for null: carried away and
  /// back a week later, it would come up tall.
  KeptBlocks standing(
    bool Function(CompactBlockKind kind, SidePanel? tab) stands,
  ) {
    CompactBlockKind? kept(CompactBlockKind? kind, SidePanel? tab) =>
        kind != null && stands(kind, tab) ? kind : null;
    var next = KeptBlocks(
      projects: projects,
      folds: folds,
      left: kept(left, null),
      health: kept(health, PanelTab.health),
    );
    for (final MapEntry(key: project, value: blocks) in projects.entries) {
      for (final MapEntry(key: tab, value: kind) in blocks.tall.entries) {
        if (!stands(kind, tab)) next = next.withTall(tab, project, null);
      }
    }
    return next;
  }

  Map<String, Object?> toJson() => {
    'left': ?left?.name,
    'health': ?health?.name,
    if (folds.isNotEmpty) 'folds': _foldsJson(folds),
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
      folds: _foldsFromJson(value['folds']),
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
    this.folds = const {},
    this.tall = const {},
    this.waitingOnly,
  });

  /// Whether a block stands folded, by the blocks he folded or opened here
  /// before each panel had folds of its own (task 662): read where [folds] say
  /// nothing, and written no more but as it was.
  final Map<CompactBlockKind, bool> folded;

  /// The same on each panel.
  final PanelFolds folds;

  /// The tall block of each tab.
  final Map<SidePanel, CompactBlockKind> tall;

  /// Whether In progress keeps only those waiting for the owner.
  final bool? waitingOnly;

  bool get isEmpty =>
      folded.isEmpty && folds.isEmpty && tall.isEmpty && waitingOnly == null;

  ProjectBlocks _withFold(
    SidePanel? panel,
    CompactBlockKind kind, {
    required bool? folded,
  }) => _with(folds: _foldOn(folds, panel, kind, folded: folded));

  ProjectBlocks _withoutPanel(OwnPanel panel) =>
      _with(folds: _withoutFoldsOf(folds, panel)).withTall(panel, null);

  ProjectBlocks withTall(SidePanel tab, CompactBlockKind? kind) => _with(
    tall: Map.unmodifiable({
      for (final MapEntry(:key, :value) in tall.entries)
        if (key != tab) key: value,
      tab: ?kind,
    }),
  );

  ProjectBlocks withWaitingOnly(bool only) => _with(waitingOnly: only);

  ProjectBlocks _with({
    PanelFolds? folds,
    Map<SidePanel, CompactBlockKind>? tall,
    bool? waitingOnly,
  }) => ProjectBlocks(
    folded: folded,
    folds: folds ?? this.folds,
    tall: tall ?? this.tall,
    waitingOnly: waitingOnly ?? this.waitingOnly,
  );

  Map<String, Object?> toJson() => {
    if (folded.isNotEmpty)
      'folded': {
        for (final MapEntry(key: kind, value: folded) in folded.entries)
          kind.name: folded,
      },
    if (folds.isNotEmpty) 'folds': _foldsJson(folds),
    if (tall.isNotEmpty)
      'tall': {
        for (final MapEntry(key: tab, value: kind) in tall.entries)
          tab.id: kind.name,
      },
    'waiting_only': ?waitingOnly,
  };

  static ProjectBlocks fromJson(Object? value) {
    if (value is! Map) return const ProjectBlocks();
    return ProjectBlocks(
      folded: _foldedFromJson(value['folded']),
      folds: _foldsFromJson(value['folds']),
      tall: Map.unmodifiable({
        if (value['tall'] case final Map stored)
          for (final MapEntry(key: name, value: block) in stored.entries)
            ?sidePanelNamed(name): ?compactBlockNamed(block),
      }),
      waitingOnly: _boolean(value['waiting_only']),
    );
  }

  static bool? _boolean(Object? value) => value is bool ? value : null;
}
