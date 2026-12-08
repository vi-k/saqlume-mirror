import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../sim/nature/species.dart';
import '../world_runner.dart';
import 'animal_portrait.dart';

/// Current animals, grouped by species, with the map's own silhouettes.
class AnimalPopulation extends StatefulWidget {
  const AnimalPopulation({super.key, required this.runner});

  final WorldRunner runner;

  @override
  State<AnimalPopulation> createState() => _AnimalPopulationState();
}

class _AnimalPopulationState extends State<AnimalPopulation> {
  Map<Species, int> _counts = {};

  @override
  void initState() {
    super.initState();
    _listen(widget.runner);
    _counts = _readCounts();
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
  void didUpdateWidget(AnimalPopulation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runner != widget.runner) {
      _unlisten(oldWidget.runner);
      _listen(widget.runner);
      _counts = _readCounts();
    }
  }

  Map<Species, int> _readCounts() {
    final counts = <Species, int>{};
    final animals = widget.runner.world?.nature.wildlife.all;
    if (animals != null) {
      for (final a in animals) {
        counts[a.species] = (counts[a.species] ?? 0) + 1;
      }
    }
    return counts;
  }

  void _refresh() {
    final counts = _readCounts();
    if (!mapEquals(counts, _counts)) setState(() => _counts = counts);
  }

  @override
  void dispose() {
    _unlisten(widget.runner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          words.worldAnimalCount(_counts.values.fold(0, (sum, n) => sum + n)),
          key: const Key('world-animal-count'),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 4),
        for (final species in Species.values)
          if (_counts[species] case final count?)
            Row(
              key: ValueKey(species),
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    size: const Size(36, 26),
                    painter: AnimalPortrait(species, Brightness.light),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    words.worldSpeciesMany(species.name),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: 8),
                Text('$count', style: theme.textTheme.bodySmall),
              ],
            ),
      ],
    );
  }
}
