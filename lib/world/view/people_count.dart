import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../world_runner.dart';

/// How many people of each tribe live in the world [runner] runs: a row
/// «Tribe Name: 4» for each tribe living, the largest first and, at equal
/// size, the lower id, under the animals of the world's data panel
/// (`AnimalPopulation`). Shown once people came (`People.comings`), «People:
/// 0» after the last tribe died out; before the first came, nothing. Follows
/// the same listeners as the animal count.
class PeopleCount extends StatefulWidget {
  const PeopleCount({super.key, required this.runner});

  final WorldRunner runner;

  @override
  State<PeopleCount> createState() => _PeopleCountState();
}

class _PeopleCountState extends State<PeopleCount> {
  /// The rows to show, largest tribe first; null before people came, empty
  /// after the last tribe died out.
  List<(int, String, int)>? _rows;

  @override
  void initState() {
    super.initState();
    _listen(widget.runner);
    _rows = _read();
  }

  void _listen(WorldRunner runner) {
    runner.addListener(_refresh);
    runner.frames.addListener(_refresh);
    runner.summaries.addListener(_refresh);
  }

  void _unlisten(WorldRunner runner) {
    runner.removeListener(_refresh);
    runner.frames.removeListener(_refresh);
    runner.summaries.removeListener(_refresh);
  }

  @override
  void didUpdateWidget(PeopleCount oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runner != widget.runner) {
      _unlisten(oldWidget.runner);
      _listen(widget.runner);
      _rows = _read();
    }
  }

  /// Id, name and number of people of each tribe, the largest first; null
  /// where none came yet. Reads the world, changes nothing.
  List<(int, String, int)>? _read() {
    final people = widget.runner.world?.people;
    if (people == null || people.comings == 0) return null;
    final rows = [
      for (final t in people.tribes) (t.id, t.name, t.people.length),
    ];
    rows.sort((a, b) => b.$3 != a.$3 ? b.$3.compareTo(a.$3) : a.$1 - b.$1);
    return rows;
  }

  void _refresh() {
    final rows = _read();
    if (!_same(rows, _rows)) setState(() => _rows = rows);
  }

  static bool _same(List<(int, String, int)>? a, List<(int, String, int)>? b) {
    if (a == null || b == null) return a == b;
    return listEquals(a, b);
  }

  @override
  void dispose() {
    _unlisten(widget.runner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    if (rows == null) return const SizedBox.shrink();
    final words = AppLocalizations.of(context)!;
    final style = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: rows.isEmpty
          ? Text(
              words.worldPeopleCount(0),
              key: const Key('world-people-count'),
              style: style,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (id, name, count) in rows)
                  Text(
                    words.worldTribeCount(name, count),
                    key: Key('world-tribe-$id'),
                    style: style,
                  ),
              ],
            ),
    );
  }
}
