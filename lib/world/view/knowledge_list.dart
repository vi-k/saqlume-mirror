import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../sim/people/knowledge.dart';
import '../sim/people/tribe.dart';
import '../world_runner.dart';
import 'ore_words.dart';

/// What the tribes of the world [runner] runs know, in groups: the
/// animals that are dangerous, those it can hunt, the poisonous foods, the
/// safe ones, the tools, the dwellings and the ores found, each with the
/// year it was learnt. A thing known
/// by several tribes is one row, with the earliest year; when not every
/// tribe knows it, «k of n know» stands beside the year. A group with
/// nothing in it is not shown; with no tribe, or nothing known, the whole
/// list is empty. Follows the summaries, as the animal count does.
class KnowledgeList extends StatefulWidget {
  const KnowledgeList({super.key, required this.runner});

  final WorldRunner runner;

  @override
  State<KnowledgeList> createState() => _KnowledgeListState();
}

class _KnowledgeListState extends State<KnowledgeList> {
  List<_Row> _known = const [];

  /// The tribes [_known] was read from: a tribe in the place of one, or
  /// another world's, knowing as many things, is read anew all the same.
  List<Tribe> _tribes = const [];

  /// How many things the tribes of [_tribes] know, all together.
  int _sum = 0;

  @override
  void initState() {
    super.initState();
    _listen(widget.runner);
    _tribes = _tribesNow();
    _sum = _sumOf(_tribes);
    _known = _read();
  }

  void _listen(WorldRunner runner) {
    runner.addListener(_refresh);
    runner.summaries.addListener(_refresh);
  }

  void _unlisten(WorldRunner runner) {
    runner.removeListener(_refresh);
    runner.summaries.removeListener(_refresh);
  }

  @override
  void didUpdateWidget(KnowledgeList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runner != widget.runner) {
      _unlisten(oldWidget.runner);
      _listen(widget.runner);
      _tribes = _tribesNow();
      _sum = _sumOf(_tribes);
      _known = _read();
    }
  }

  List<Tribe> _tribesNow() =>
      widget.runner.world?.people.tribes.toList() ?? const [];

  static int _sumOf(List<Tribe> tribes) =>
      tribes.fold(0, (n, t) => n + t.knowledge.entries.length);

  /// What the tribes know now, one row for a thing, earliest year first and,
  /// at the same year, in the order the first tribe to know it comes; reads
  /// the world, changes nothing.
  List<_Row> _read() {
    final tribes = _tribesNow();
    final rows = <_Row>[];
    for (final t in tribes) {
      for (final k in t.knowledge.entries) {
        final at = rows.indexWhere(
          (r) => r.known.same(
            k.what,
            species: k.species,
            food: k.food,
            sort: k.sort,
            ore: k.ore,
          ),
        );
        if (at < 0) {
          rows.add(_Row(k, 1));
        } else {
          final r = rows[at];
          rows[at] = _Row(r.known.year <= k.year ? r.known : k, r.by + 1);
        }
      }
    }
    final order = {for (var i = 0; i < rows.length; i++) rows[i]: i};
    rows.sort((a, b) {
      final c = a.known.year.compareTo(b.known.year);
      return c != 0 ? c : order[a]!.compareTo(order[b]!);
    });
    return rows;
  }

  void _refresh() {
    final tribes = _tribesNow();
    final sum = _sumOf(tribes);
    final same =
        tribes.length == _tribes.length &&
        [
          for (var i = 0; i < tribes.length; i++)
            identical(tribes[i], _tribes[i]),
        ].every((b) => b);
    if (!same || sum != _sum) {
      setState(() {
        _tribes = tribes;
        _sum = sum;
        _known = _read();
      });
    }
  }

  @override
  void dispose() {
    _unlisten(widget.runner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_known.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final groups = [
      ([Knowing.dangerous], words.worldKnowledgeDangerous),
      ([Knowing.canHunt], words.worldKnowledgeCanHunt),
      ([Knowing.poisonous], words.worldKnowledgePoisonous),
      ([Knowing.edible], words.worldKnowledgeEdible),
      (
        [
          Knowing.stone,
          Knowing.vessels,
          Knowing.fire,
          Knowing.well,
          Knowing.raft,
        ],
        words.worldKnowledgeTools,
      ),
      (
        [Knowing.shelter, Knowing.fence, Knowing.quarry],
        words.worldKnowledgeDwelling,
      ),
      ([Knowing.ore], words.worldOresTitle),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (whats, title) in groups)
          if (_known.where((r) => whats.contains(r.known.what)).toList()
              case final list when list.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 2),
              child: Text(
                title,
                key: ValueKey(whats.first),
                style: theme.textTheme.labelSmall,
              ),
            ),
            for (final r in list)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _name(r.known, words),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (r.by < _tribes.length) ...[
                    Text(
                      words.worldKnowledgeKnownBy(r.by, _tribes.length),
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    words.worldYear(r.known.year),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
          ],
        const SizedBox(height: 8),
      ],
    );
  }

  /// The words for a thing known: the animal, the food with its sort, or
  /// the tool or the dwelling.
  static String _name(Known k, AppLocalizations words) {
    if (k.what == Knowing.stone) return words.worldKnowledgeKnappedStone;
    if (k.what == Knowing.vessels) return words.worldKnowledgeVessels;
    if (k.what == Knowing.shelter) return words.worldKnowledgeShelter;
    if (k.what == Knowing.fence) return words.worldKnowledgeFence;
    if (k.what == Knowing.fire) return words.worldKnowledgeFire;
    if (k.what == Knowing.well) return words.worldKnowledgeWell;
    if (k.what == Knowing.raft) return words.worldKnowledgeRaft;
    if (k.what == Knowing.quarry) return words.worldKnowledgeQuarry;
    if (k.ore case final o?) return oreName(words, o);
    final species = k.species;
    if (species != null) return words.worldSpeciesMany(species.name);
    final food = k.food;
    if (food == null) return '';
    final sort = switch (k.sort) {
      final int i when i >= 0 && i < food.sorts.length => food.sorts[i],
      _ => '',
    };
    return switch (food.name) {
      'berries' => words.worldFoodSortBerries(sort),
      'mushrooms' => words.worldFoodSortMushrooms(sort),
      final f => words.worldFood(f),
    };
  }
}

/// A thing known, in the earliest year any tribe learnt it, and how many
/// tribes [by] know it.
class _Row {
  const _Row(this.known, this.by);

  final Known known;
  final int by;
}
