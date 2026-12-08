import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../panel/compact_block.dart';
import '../sim/chronicle.dart';
import '../sim/world.dart';
import '../world_runner.dart';
import 'animal_population.dart';
import 'chronicle_words.dart';
import 'knowledge_list.dart';
import 'people_count.dart';

/// The chronicle of the world [runner] runs, the newest line first, under
/// the year each line fell in: the right panel's «World» tab, in place of
/// the blocks.
///
/// The lines of a year stand under one heading, and those of creation under
/// «Creation». With no world, or none of its lines yet, one line says that
/// nothing has happened. The panel names the tab over it and has the ground
/// under it: the chronicle draws no heading of its own and no [Scaffold],
/// only the panel's ground colour.
class ChroniclePanel extends StatefulWidget {
  const ChroniclePanel({super.key, required this.runner});

  final WorldRunner runner;

  @override
  State<ChroniclePanel> createState() => _ChroniclePanelState();
}

class _ChroniclePanelState extends State<ChroniclePanel> {
  WorldRunner get runner => widget.runner;

  @override
  void initState() {
    super.initState();
    runner.summaryShown = true;
  }

  @override
  void didUpdateWidget(ChroniclePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runner != runner) {
      oldWidget.runner.summaryShown = false;
      runner.summaryShown = true;
    }
  }

  @override
  void dispose() {
    runner.summaryShown = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    return Material(
      color: theme.colorScheme.surface,
      child: ListenableBuilder(
        listenable: Listenable.merge([runner, runner.summaries]),
        builder: (context, _) {
          final world = runner.world;
          final items = world == null ? const <Widget>[] : _items(world);
          return ListView(
            key: const Key('world-chronicle'),
            padding: const EdgeInsets.fromLTRB(
              panelSidePadding,
              6,
              panelSidePadding,
              6,
            ),
            children: [
              if (world != null) ...[
                AnimalPopulation(runner: runner),
                PeopleCount(runner: runner),
                const SizedBox(height: 8),
                KnowledgeList(runner: runner),
                const SizedBox(height: 4),
              ],
              if (items.isEmpty)
                Text(
                  words.worldChronicleEmpty,
                  style: theme.textTheme.bodySmall,
                )
              else
                ...items,
            ],
          );
        },
      ),
    );
  }

  /// The lines of [world]'s chronicle, newest first, a year's heading
  /// before the first line of each year.
  static List<Widget> _items(World world) {
    final items = <Widget>[];
    int? last;
    for (final e in world.chronicle.entries.reversed) {
      final year = world.yearAt(e.tick);
      if (items.isEmpty || year != last) {
        items.add(_YearHeading(year: year, first: items.isEmpty));
        last = year;
      }
      items.add(_Line(entry: e));
    }
    return items;
  }
}

/// The heading over the lines of [year]: «Year 12», or «Creation» for the
/// lines of creation (`null`).
class _YearHeading extends StatelessWidget {
  const _YearHeading({required this.year, required this.first});

  final int? year;

  /// Whether it heads the newest year, the first of the chronicle's lines.
  final bool first;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final year = this.year;
    return Padding(
      padding: EdgeInsets.only(top: first ? 2 : 8, bottom: 2),
      child: Text(
        year == null ? words.worldGenesis : words.worldYear(year),
        style: quieted(theme, theme.textTheme.labelSmall),
      ),
    );
  }
}

/// One line of the chronicle in the app's language.
class _Line extends StatelessWidget {
  const _Line({required this.entry});

  final ChronicleEntry entry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 2),
    child: Text(
      chronicleLine(entry, AppLocalizations.of(context)!),
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );
}
