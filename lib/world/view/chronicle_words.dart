import '../../l10n/app_localizations.dart';
import '../sim/chronicle.dart';

/// The words of one chronicle line in the language of [words].
///
/// The entry keeps the event and its arguments, not the sentence, so the same
/// chronicle reads in whichever language the app speaks now. An argument the
/// sentence does not know falls to the plain wording; a kind of animal the
/// words do not know is told as animals. A line of a tribe names it when the
/// entry has its `tribe`.
String chronicleLine(ChronicleEntry e, AppLocalizations words) {
  String species() => words.worldSpeciesMany(e.args['species'] ?? '');
  String count() => e.args['count'] ?? '?';
  // Named only once more than one tribe lived; before, the plain wording.
  final tribe = e.args['tribe'];
  return switch (e.event) {
    ChronicleEvent.emptyWater => words.worldEventEmptyWater,
    ChronicleEvent.landRose => words.worldEventLandRose,
    ChronicleEvent.waterCame => words.worldEventWaterCame(e.args['mode'] ?? ''),
    ChronicleEvent.landGreened => words.worldEventLandGreened(
      e.args['trees'] ?? '',
    ),
    ChronicleEvent.animalsCame => words.worldEventAnimalsCame,
    ChronicleEvent.speciesLongGone => words.worldEventSpeciesLongGone(
      species(),
    ),
    ChronicleEvent.speciesGone => words.worldEventSpeciesGone(species()),
    ChronicleEvent.speciesBack => words.worldEventSpeciesBack(species()),
    ChronicleEvent.speciesNeverBack => words.worldEventSpeciesNeverBack(
      species(),
    ),
    ChronicleEvent.groveLost => words.worldEventGroveLost(e.args['wet'] ?? ''),
    ChronicleEvent.forestFire when e.args['cause'] == 'hearth' =>
      tribe == null
          ? words.worldEventHearthFire(
              e.args['trees'] ?? '?',
              e.args['animals'] ?? '?',
            )
          : words.worldEventHearthFireIn(
              tribe,
              e.args['trees'] ?? '?',
              e.args['animals'] ?? '?',
            ),
    // A fire written before causes were was lightning's.
    ChronicleEvent.forestFire => words.worldEventForestFire(
      e.args['cause'] ?? 'lightning',
      e.args['trees'] ?? '?',
      e.args['animals'] ?? '?',
    ),
    ChronicleEvent.crowded => words.worldEventCrowded(species(), count()),
    ChronicleEvent.starved => words.worldEventStarved(species(), count()),
    ChronicleEvent.leftForWater => words.worldEventLeftForWater(
      species(),
      count(),
    ),
    ChronicleEvent.leftForLand => words.worldEventLeftForLand(
      species(),
      count(),
    ),
    ChronicleEvent.forestThick => words.worldEventForestThick(
      e.args['trees'] ?? '?',
    ),
    ChronicleEvent.century => words.worldEventCentury(
      e.args['forest'] ?? '?',
      e.args['animals'] ?? '?',
    ),
    ChronicleEvent.volcanoSmoke => words.worldEventVolcanoSmoke,
    ChronicleEvent.volcanoErupted =>
      (int.tryParse(e.args['land'] ?? '') ?? 0) > 0
          ? words.worldEventVolcanoEruptedLand(
              e.args['trees'] ?? '?',
              e.args['animals'] ?? '?',
              e.args['land']!,
            )
          : words.worldEventVolcanoErupted(
              e.args['trees'] ?? '?',
              e.args['animals'] ?? '?',
            ),
    ChronicleEvent.ashFell => words.worldEventAshFell,
    ChronicleEvent.peopleCame => words.worldEventPeopleCame(count()),
    ChronicleEvent.newPeopleCame => words.worldEventNewPeopleCame(count()),
    ChronicleEvent.learnedPoison =>
      tribe == null
          ? words.worldEventLearnedPoison(
              e.args['name'] ?? '?',
              e.args['she'] ?? 'false',
              _sortOf(e.args['food'] ?? '', e.args['sort'] ?? '', words),
            )
          : words.worldEventLearnedPoisonIn(
              e.args['name'] ?? '?',
              tribe,
              e.args['she'] ?? 'false',
              _sortOf(e.args['food'] ?? '', e.args['sort'] ?? '', words),
            ),
    ChronicleEvent.learnedDanger =>
      tribe == null
          ? words.worldEventLearnedDanger(
              e.args['name'] ?? '?',
              e.args['she'] ?? 'false',
              species(),
            )
          : words.worldEventLearnedDangerIn(
              e.args['name'] ?? '?',
              tribe,
              e.args['she'] ?? 'false',
              species(),
            ),
    ChronicleEvent.firstHunt =>
      tribe == null
          ? words.worldEventFirstHunt(
              e.args['name'] ?? '?',
              e.args['others'] ?? '?',
              species(),
            )
          : words.worldEventFirstHuntIn(
              e.args['name'] ?? '?',
              tribe,
              e.args['others'] ?? '?',
              species(),
            ),
    ChronicleEvent.learnedStone =>
      tribe == null
          ? words.worldEventLearnedStone
          : words.worldEventLearnedStoneIn(tribe),
    ChronicleEvent.learnedVessels =>
      tribe == null
          ? words.worldEventLearnedVessels
          : words.worldEventLearnedVesselsIn(tribe),
    ChronicleEvent.learnedShelter =>
      tribe == null
          ? words.worldEventLearnedShelter
          : words.worldEventLearnedShelterIn(tribe),
    ChronicleEvent.settled =>
      tribe == null
          ? words.worldEventSettled
          : words.worldEventSettledIn(tribe),
    ChronicleEvent.settlementEmptied => words.worldEventSettlementEmptied(
      tribe ?? '?',
    ),
    ChronicleEvent.learnedFire =>
      e.args['blaze'] == 'true'
          ? tribe == null
                ? words.worldEventLearnedFireBlaze
                : words.worldEventLearnedFireBlazeIn(tribe)
          : tribe == null
          ? words.worldEventLearnedFire
          : words.worldEventLearnedFireIn(tribe),
    ChronicleEvent.learnedWell =>
      tribe == null
          ? words.worldEventLearnedWell
          : words.worldEventLearnedWellIn(tribe),
    ChronicleEvent.learnedRaft =>
      tribe == null
          ? words.worldEventLearnedRaft
          : words.worldEventLearnedRaftIn(tribe),
    ChronicleEvent.tiedRaft =>
      tribe == null
          ? words.worldEventTiedRaft(e.args['water'] ?? '')
          : words.worldEventTiedRaftIn(tribe, e.args['water'] ?? ''),
    ChronicleEvent.crossedRaft =>
      tribe == null
          ? words.worldEventCrossedRaft
          : words.worldEventCrossedRaftIn(tribe),
    ChronicleEvent.dugWell =>
      tribe == null
          ? words.worldEventDugWell
          : words.worldEventDugWellIn(tribe),
    ChronicleEvent.dryPit =>
      tribe == null ? words.worldEventDryPit : words.worldEventDryPitIn(tribe),
    ChronicleEvent.learnedQuarry =>
      tribe == null
          ? words.worldEventLearnedQuarry
          : words.worldEventLearnedQuarryIn(tribe),
    ChronicleEvent.builtStoneHouse =>
      tribe == null
          ? words.worldEventBuiltStoneHouse
          : words.worldEventBuiltStoneHouseIn(tribe),
    ChronicleEvent.foundOre =>
      tribe == null
          ? words.worldEventFoundOre(e.args['ore'] ?? '')
          : words.worldEventFoundOreIn(tribe, e.args['ore'] ?? ''),
    ChronicleEvent.learnedFence =>
      tribe == null
          ? words.worldEventLearnedFence(species())
          : words.worldEventLearnedFenceIn(tribe, species()),
    ChronicleEvent.tribeMoved =>
      tribe == null
          ? words.worldEventTribeMoved
          : words.worldEventTribeMovedIn(tribe),
    ChronicleEvent.tribeDied =>
      tribe == null
          ? words.worldEventTribeDied
          : words.worldEventTribeDiedIn(tribe),
    ChronicleEvent.tribeSplit => words.worldEventTribeSplit(
      e.args['tribe'] ?? '?',
      count(),
      e.args['newTribe'] ?? '?',
    ),
  };
}

/// The words of the sort [sort] of [food], as the chronicle names a food
/// of sorts: «красные ягоды», «грибы с красной шляпкой».
String _sortOf(String food, String sort, AppLocalizations words) =>
    switch (food) {
      'berries' => words.worldFoodSortBerries(sort),
      'mushrooms' => words.worldFoodSortMushrooms(sort),
      _ => words.worldFood(food),
    };
