import 'preset.dart';

/// Ores and other raw materials a world may hold.
enum Ore { copper, tin, iron, silver, gold, salt, marble, obsidian, sulfur }

/// What the land is given at creation: a preset, its three settings, the
/// ores to lay and whether fire is at hand. Written to disk by case name,
/// so renaming a case breaks saved worlds.
final class StartConditions {
  const StartConditions({
    required this.preset,
    this.water = Amount.usual,
    this.forest = Amount.usual,
    this.mountains = Amount.usual,
    required this.ores,
    this.fire = true,
  });

  /// [preset] as it is: usual settings, every ore it has, and fire.
  factory StartConditions.of(Preset preset) => StartConditions(
    preset: preset,
    ores: Set.unmodifiable({
      for (final d in presetSpecs[preset]!.deposits) d.ore,
    }),
  );

  /// Reads conditions written by [toJson]. Conditions written before the
  /// presets have no `preset` and throw.
  factory StartConditions.fromJson(Map<String, Object?> json) {
    return StartConditions(
      preset: Preset.values.byName(json['preset']! as String),
      water: Amount.values.byName(json['water']! as String),
      forest: Amount.values.byName(json['forest']! as String),
      mountains: Amount.values.byName(json['mountains']! as String),
      ores: Set.unmodifiable({
        for (final name in json['ores']! as List<Object?>)
          Ore.values.byName(name! as String),
      }),
      fire: json['fire']! as bool,
    );
  }

  /// The land the world grows from.
  final Preset preset;

  /// How much water the preset has: less, as it is, or more.
  final Amount water;

  /// How much of the preset's land is under trees.
  final Amount forest;

  /// How much of the preset's land is mountain, and how high.
  final Amount mountains;

  /// The ores laid; ores the preset does not have are never laid.
  final Set<Ore> ores;

  /// Whether fire is at hand from the start; see [hasFire].
  final bool fire;

  /// The numbers of [preset].
  PresetSpec get spec => presetSpecs[preset]!;

  /// Whether the world has fire: chosen in [fire], or given by the land
  /// itself whatever the choice, as the volcano gives it.
  bool get hasFire => fire || spec.alwaysFire;

  Map<String, Object?> toJson() => {
    'preset': preset.name,
    'water': water.name,
    'forest': forest.name,
    'mountains': mountains.name,
    // Sorted by enum order so the same conditions write the same file.
    'ores': [
      for (final o in Ore.values)
        if (ores.contains(o)) o.name,
    ],
    'fire': fire,
  };

  @override
  bool operator ==(Object other) =>
      other is StartConditions &&
      other.preset == preset &&
      other.water == water &&
      other.forest == forest &&
      other.mountains == mountains &&
      other.fire == fire &&
      other.ores.length == ores.length &&
      other.ores.containsAll(ores);

  @override
  int get hashCode => Object.hash(
    preset,
    water,
    forest,
    mountains,
    fire,
    Object.hashAllUnordered(ores),
  );
}
