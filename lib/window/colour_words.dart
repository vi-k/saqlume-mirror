import '../app/formatting.dart' show formatHomePath;
import '../console/drawer_colour.dart';
import '../launch/new_session_rules.dart' show absoluteFolder;
import '../panel/block_arrangement.dart';
import '../panel/block_colour.dart';
import '../panel/blocks/section_colours.dart';
import 'kept_queues.dart';

/// The colours the owner chose, as the settings file has them (task 565):
/// `blue processes`, the colour first and all after the space what wears it.
/// The names are the helper's (`SettingColours`): in words joined by `_`, as
/// `muted_red` and `tracker_backlog`.

String _snake(String name) => name.replaceAllMapped(
  RegExp('[A-Z]'),
  (capital) => '_${capital[0]!.toLowerCase()}',
);

final _hues = {for (final hue in SectionHue.values) _snake(hue.name): hue};
final _painted = {
  for (final kind in compactBlockOrder)
    if (blockTakesColour(kind) && defaultCharts(kind) == null)
      _snake(kind.name): kind,
};

(String, String)? _split(String word) => switch (word.indexOf(' ')) {
  -1 => null,
  final space => (word.substring(0, space), word.substring(space + 1)),
};

/// Grey is said by silence, as no choice is: a block looks the same by both.
List<String> blockColourWords(Map<CompactBlockKind, DrawerColour> colours) => [
  for (final MapEntry(key: name, value: kind) in _painted.entries)
    if (colours[kind] case final colour? when colour.hue != SectionHue.grey)
      '${_snake(colour.wire)} $name',
];

/// A block or a colour of a later build is passed over.
Map<CompactBlockKind, DrawerColour> blockColoursOf(List<String> words) =>
    Map.unmodifiable({
      for (final word in words)
        if (_split(word) case (final colour, final name))
          ?_painted[name]: ?_blockColour(colour, _painted[name]),
    });

DrawerColour? _blockColour(String said, CompactBlockKind? kind) =>
    switch (said) {
      'session' => const DrawerColour.session(),
      'machine' when kind != null && blockTakesMachine(kind) =>
        const DrawerColour.machine(),
      _ => switch (_hues[said]) {
        null || SectionHue.grey => null,
        final hue => DrawerColour.hue(hue),
      },
    };

/// A queue is named by its project's folder from [home] and its own name:
/// `~/work/app#deploy`.
List<String> queueColourWords(KeptQueues queues, {required String home}) =>
    ([
          for (final MapEntry(key: project, value: its)
              in queues.projects.entries)
            for (final MapEntry(key: name, value: hue) in its.colours.entries)
              if (hue != SectionHue.grey)
                (
                  hue: hue,
                  name: '${formatHomePath(project, home: home)}#$name',
                ),
        ]..sort((a, b) => a.name.compareTo(b.name)))
        .map((queue) => '${_snake(queue.hue.name)} ${queue.name}')
        .toList();

/// [queues] in the colours of [words] and no other, their order and those
/// folded as they were.
KeptQueues queuesInColours(
  KeptQueues queues,
  List<String> words, {
  required String home,
}) {
  final said = <String, Map<String, SectionHue>>{};
  for (final word in words) {
    if (_split(word) case (final colour, final queue)) {
      final hue = _hues[colour];
      final (project, name) = _queueNamed(queue);
      if (hue == null || hue == SectionHue.grey || name.isEmpty) continue;
      (said[absoluteFolder(project, home: home) ?? project] ??= {})[name] = hue;
    }
  }
  var next = queues;
  for (final project in {...queues.projects.keys, ...said.keys}) {
    next = next.withProject(
      project,
      queues.at(project).withColours(said[project] ?? const {}),
    );
  }
  return next;
}

/// A branch's queue is `@` and the branch, whose name may have a `#` in it, as
/// a folder's may; a project's own has neither.
(String project, String name) _queueNamed(String said) {
  final branch = said.indexOf('#@');
  final at = branch < 0 ? said.lastIndexOf('#') : branch;
  return at < 0 ? (said, '') : (said.substring(0, at), said.substring(at + 1));
}
