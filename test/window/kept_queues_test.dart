import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/project_queue.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/window/kept_queues.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';

/// What the window keeps of the projects' queues (task 598): their order,
/// colours and folds, each project's apart.
void main() {
  const app = '/p/app';
  const other = '/p/other';

  List<ProjectQueue> queues(List<String> names, {String project = app}) => [
    for (final name in names)
      ProjectQueue.tryFromJson(queueJson(project: project, name: name))!,
  ];

  test('outlives the window, each project\'s apart', () {
    final layout = WindowLayout.initial
        .withQueueOrder(app, ['show', '@main'])
        .withQueueColour(app, '@main', SectionHue.green)
        .withQueueFolded(app, 'show', panel: PanelTab.queues, folded: true)
        .withQueueFolded(other, 'show', panel: PanelTab.queues, folded: true)
        .withQueueFolded(other, 'show', panel: PanelTab.queues, folded: false);
    final kept = WindowLayout.decode(layout.encode())!.keptQueues;
    expect(kept.projects.keys, [app]);
    expect(kept.at(app).order, ['show', '@main']);
    expect(kept.at(app).colours, {'@main': SectionHue.green});
    expect(kept.at(app).folded, {'show'});
    expect(kept.at(null).isEmpty, isTrue);
    final grey = layout.withQueueColour(app, '@main', null).keptQueues.at(app);
    expect(grey.colours, isEmpty);
  });

  test('what cannot be read is left out, and the rest is read', () {
    final kept = KeptQueues.fromJson({
      app: {
        'order': ['a', 3, 'a', 'b'],
        'colours': {'a': 'no such colour', 'b': 'green', 'c': 5},
        'folded': 'a',
      },
      other: 'broken',
      '/p/empty': {'order': <Object?>[]},
    });
    expect(kept.projects.keys, [app]);
    expect(kept.at(app).order, ['a', 'b']);
    expect(kept.at(app).colours, {'b': SectionHue.green});
    expect(kept.at(app).folded, isEmpty);
    expect(KeptQueues.fromJson('broken').projects, isEmpty);
  });

  test('a queue new to a kept order goes under those that came before it', () {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    addTearDown(window.dispose);
    List<String> order() => window.layout.keptQueues.at(app).order;

    // Nothing is written before he moves one.
    window.seeQueues(queues(['a', 'b']));
    expect(memory.writes, isEmpty);
    window.setQueueOrder(app, ['b', 'a']);
    final written = memory.writes.length;
    window
      ..seeQueues(queues(['a', 'b']))
      ..seeQueues(queues(['a', 'b'], project: other))
      ..seeQueues(null);
    expect(memory.writes, hasLength(written));

    window
      ..seeQueues(queues(['a', 'b', 'plain']))
      ..seeQueues(queues(['a', 'b', 'plain', '@branch']));
    expect(order(), ['b', 'a', 'plain', '@branch']);
    // A branch's queue gone and back finds its place.
    window
      ..seeQueues(queues(['a', 'b', 'plain']))
      ..seeQueues(queues(['a', 'b', 'plain', 'later', '@branch']));
    expect(order(), ['b', 'a', 'plain', '@branch', 'later']);
  });
}
