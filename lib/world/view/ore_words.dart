import '../../l10n/app_localizations.dart';
import '../sim/start_conditions.dart';

/// The name of [o] in the language of [words], as the start form and the
/// knowledge of the tribes write it.
String oreName(AppLocalizations words, Ore o) => switch (o) {
  Ore.copper => words.worldOreCopper,
  Ore.tin => words.worldOreTin,
  Ore.iron => words.worldOreIron,
  Ore.silver => words.worldOreSilver,
  Ore.gold => words.worldOreGold,
  Ore.salt => words.worldOreSalt,
  Ore.marble => words.worldOreMarble,
  Ore.obsidian => words.worldOreObsidian,
  Ore.sulfur => words.worldOreSulfur,
};
