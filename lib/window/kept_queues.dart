import 'package:flutter/foundation.dart';

import '../core/model/project_queue.dart';
import '../panel/blocks/section_colours.dart';

/// What the owner left of the projects' queues on the Queues tab (task 598):
/// the order they stand in, the colours he gave them and those he folded.
///
/// The window's own rather than the helper's, where the sections of the agents
/// have theirs: a press needs no answer, and the names of branches come without
/// end while the helper's settings hold 16 KB. The colours stand in the
/// settings file too, for a session to change (task 565).
@immutable
final class KeptQueues {
  const KeptQueues([this.projects = const {}]);

  /// By [ProjectQueue.project]; one he changed nothing in is not here.
  final Map<String, ProjectQueues> projects;

  ProjectQueues at(String? project) =>
      projects[project] ?? const ProjectQueues();

  KeptQueues withProject(String project, ProjectQueues queues) => KeptQueues(
    Map.unmodifiable({
      for (final MapEntry(:key, :value) in projects.entries)
        if (key != project) key: value,
      if (!queues.isEmpty) project: queues,
    }),
  );

  /// The same with the names of [queues] a kept order does not have put last in
  /// it, so that a new queue stands under every one that came before it; itself
  /// when there is none. A project whose order he never changed keeps none.
  KeptQueues seeing(List<ProjectQueue> queues) {
    var next = this;
    for (final MapEntry(key: project, value: its) in projects.entries) {
      if (its.order.isEmpty) continue;
      final fresh = [
        for (final queue in queuesInOrder(queues, project))
          if (!its.order.contains(queue.name)) queue.name,
      ];
      if (fresh.isEmpty) continue;
      next = next.withProject(project, its.withOrder([...its.order, ...fresh]));
    }
    return next;
  }

  Map<String, Object?> toJson() => {
    for (final MapEntry(key: project, value: queues) in projects.entries)
      project: queues.toJson(),
  };

  static KeptQueues fromJson(Object? value) => KeptQueues(
    Map.unmodifiable({
      if (value is Map)
        for (final MapEntry(key: project, value: stored) in value.entries)
          if (project is String)
            if (ProjectQueues.fromJson(stored) case final queues
                when !queues.isEmpty)
              project: queues,
    }),
  );
}

/// One project's, by [ProjectQueue.name]. A name stays once its queue is gone:
/// a branch's queue comes back to its place with its colour.
@immutable
final class ProjectQueues {
  const ProjectQueues({
    this.order = const [],
    this.colours = const {},
    this.folded = const {},
  });

  /// Empty till he moves the first one: see [queuesInOrder].
  final List<String> order;

  /// The colours he chose; a queue not here is grey.
  final Map<String, SectionHue> colours;
  final Set<String> folded;

  bool get isEmpty => order.isEmpty && colours.isEmpty && folded.isEmpty;

  ProjectQueues withOrder(List<String> order) => ProjectQueues(
    order: List.unmodifiable(order),
    colours: colours,
    folded: folded,
  );

  ProjectQueues withColour(String name, SectionHue? hue) => ProjectQueues(
    order: order,
    colours: Map.unmodifiable({
      for (final MapEntry(:key, :value) in colours.entries)
        if (key != name) key: value,
      name: ?hue,
    }),
    folded: folded,
  );

  ProjectQueues withColours(Map<String, SectionHue> colours) => ProjectQueues(
    order: order,
    colours: Map.unmodifiable(colours),
    folded: folded,
  );

  ProjectQueues withFolded(String name, {required bool folded}) =>
      ProjectQueues(
        order: order,
        colours: colours,
        folded: Set.unmodifiable({
          for (final kept in this.folded)
            if (kept != name) kept,
          if (folded) name,
        }),
      );

  Map<String, Object?> toJson() => {
    if (order.isNotEmpty) 'order': order,
    if (colours.isNotEmpty)
      'colours': {
        for (final MapEntry(key: name, value: hue) in colours.entries)
          name: hue.name,
      },
    if (folded.isNotEmpty) 'folded': [...folded],
  };

  /// What was written, without what this build cannot read.
  static ProjectQueues fromJson(Object? value) {
    if (value is! Map) return const ProjectQueues();
    List<String> names(Object? stored) =>
        List.unmodifiable({if (stored is List) ...stored.whereType<String>()});
    return ProjectQueues(
      order: names(value['order']),
      colours: Map.unmodifiable({
        if (value['colours'] case final Map stored)
          for (final MapEntry(key: name, value: hue) in stored.entries)
            if (name is String && hue is String) name: ?sectionHueNamed(hue),
      }),
      folded: Set.unmodifiable(names(value['folded'])),
    );
  }
}
