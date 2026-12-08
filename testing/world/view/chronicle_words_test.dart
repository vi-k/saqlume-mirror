import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/nature/volcano.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/view/chronicle_words.dart';

String _waterLine(String mode, AppLocalizations words) => chronicleLine(
  ChronicleEntry(
    tick: 0,
    event: ChronicleEvent.waterCame,
    args: {'mode': mode},
  ),
  words,
);

String _line(
  ChronicleEvent event,
  Map<String, String> args,
  AppLocalizations words,
) => chronicleLine(ChronicleEntry(tick: 0, event: event, args: args), words);

void main() {
  test('every water of every preset has its own chronicle line', () {
    for (final locale in const [Locale('en'), Locale('ru')]) {
      final words = lookupAppLocalizations(locale);
      final fallback = _waterLine('no such water', words);
      for (final MapEntry(key: preset, value: spec) in presetSpecs.entries) {
        for (final a in Amount.values) {
          for (final m in Amount.values) {
            final key = spec.chronicleOf(a, m);
            expect(
              _waterLine(key, words),
              isNot(fallback),
              reason: '$locale $preset water $a mountains $m: "$key"',
            );
          }
        }
      }
    }
  });

  test('water without rivers does not tell of rivers', () {
    for (final MapEntry(key: preset, value: spec) in presetSpecs.entries) {
      for (final a in Amount.values) {
        if (spec.water.of(a).rivers.high > 0) continue;
        for (final m in Amount.values) {
          expect(
            spec.chronicleOf(a, m),
            isNot(anyOf('rivers', 'riversToEdge')),
            reason: '$preset water $a mountains $m',
          );
        }
      }
    }
  });

  test('no line tells of mountains a land has not, or of an edge the sea '
      'holds', () {
    for (final MapEntry(key: preset, value: spec) in presetSpecs.entries) {
      for (final a in Amount.values) {
        for (final m in Amount.values) {
          final key = spec.chronicleOf(a, m);
          final why = '$preset water $a mountains $m: "$key"';
          if (spec.mountains.of(m) == 0) {
            expect(key, isNot(anyOf('rivers', 'streams')), reason: why);
          }
          if (spec.water.of(a).seaEdge) {
            expect(key, isNot('riversToEdge'), reason: why);
          }
        }
      }
    }
  });

  test('marshes and deltas have their words', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(_waterLine('marsh', en), 'Marshes spread over the low ground.');
    expect(
      _waterLine('delta', en),
      'The river split into arms towards the sea.',
    );
    expect(_waterLine('marsh', ru), 'Болота разлились по низинам.');
    expect(_waterLine('delta', ru), 'Река разделилась на рукава к морю.');
  });

  test('rivers without mountains and islands have their words', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(
      _waterLine('riversToEdge', en),
      'Rivers ran to the edge of the land.',
    );
    expect(_waterLine('islands', en), "Water filled the islands' hollows.");
    expect(_waterLine('riversToEdge', ru), 'Реки потекли к краю земли.');
    expect(_waterLine('islands', ru), 'Вода наполнила низины островов.');
  });

  test('rivers to the sea and streams without mountains have their words', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(_waterLine('riversToSea', en), 'Rivers ran to the sea.');
    expect(_waterLine('streamsOverLand', en), 'Streams ran over the land.');
    expect(_waterLine('riversToSea', ru), 'Реки потекли к морю.');
    expect(_waterLine('streamsOverLand', ru), 'По земле побежали ручьи.');
  });
  test('a treeless world says no tree grew', () {
    // The desert with every setting at less has no oasis and no palm.
    final world = World.create(
      StartConditions(
        preset: Preset.desert,
        water: Amount.less,
        forest: Amount.less,
        mountains: Amount.less,
        ores: StartConditions.of(Preset.desert).ores,
      ),
      1,
    );
    while (world.phase != WorldPhase.life) {
      world.step();
    }
    final greened = world.chronicle.entries.singleWhere(
      (e) => e.event == ChronicleEvent.landGreened,
    );
    expect(greened.args['trees'], 'none');
    expect(
      chronicleLine(greened, lookupAppLocalizations(const Locale('en'))),
      'Grass came up; no tree grew.',
    );
    expect(
      chronicleLine(greened, lookupAppLocalizations(const Locale('ru'))),
      'Поднялась трава; деревья не выросли.',
    );
  });

  test("nature's lines read in both languages", () {
    final en = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));
    const wolf = {'species': 'wolf'};
    const lines = <(ChronicleEvent, Map<String, String>, String, String)>[
      (
        ChronicleEvent.animalsCame,
        {},
        'Animals appeared on the land.',
        'На земле появились звери.',
      ),
      (
        ChronicleEvent.speciesLongGone,
        wolf,
        'No wolves have been seen here for twenty years.',
        'Уже двадцать лет здесь не живут волки.',
      ),
      (
        ChronicleEvent.speciesGone,
        wolf,
        'The last wolves left or died; none live here now.',
        'Последние волки ушли или умерли; вида на земле нет.',
      ),
      (
        ChronicleEvent.speciesBack,
        wolf,
        'From beyond the edge, wolves came back.',
        'Из-за края снова пришли волки.',
      ),
      (
        ChronicleEvent.speciesNeverBack,
        wolf,
        'No way leads here from beyond the edge: wolves will not come back.',
        'Из-за края сюда не дойти: волки больше не вернутся.',
      ),
      (
        ChronicleEvent.groveLost,
        {'wet': 'yes'},
        'The grove by the water died, and no living tree can seed it '
            'again.',
        'Роща у воды погибла, и ни одно живое дерево до неё не досеет.',
      ),
      (
        ChronicleEvent.groveLost,
        {'wet': 'no'},
        'The grove died, and no living tree can seed it again.',
        'Роща погибла, и ни одно живое дерево до неё не досеет.',
      ),
      (
        ChronicleEvent.forestFire,
        {'trees': '412', 'animals': '9', 'cause': 'lightning'},
        'Lightning set the forest alight. Trees burnt: 412; animals killed '
            'by the fire: 9.',
        'Молния подожгла лес: сгорело деревьев — 412, в огне погибло '
            'зверей — 9.',
      ),
      (
        ChronicleEvent.forestFire,
        {'trees': '75', 'animals': '2', 'cause': 'volcano'},
        'The volcano set the forest alight. Trees burnt: 75; animals '
            'killed by the fire: 2.',
        'Вулкан поджёг лес: сгорело деревьев — 75, в огне погибло '
            'зверей — 2.',
      ),
      (
        ChronicleEvent.forestFire,
        {'trees': '30', 'animals': '1', 'cause': 'hearth'},
        "The tribe's hearth set the forest alight. Trees burnt: 30; "
            'animals killed by the fire: 1.',
        'От очага племени загорелся лес: сгорело деревьев — 30, в огне '
            'погибло зверей — 1.',
      ),
      (
        ChronicleEvent.forestFire,
        {'trees': '30', 'animals': '1', 'cause': 'hearth', 'tribe': 'Ая'},
        'The hearth of the tribe Ая set the forest alight. Trees burnt: 30; '
            'animals killed by the fire: 1.',
        'От очага племени Ая загорелся лес: сгорело деревьев — 30, в огне '
            'погибло зверей — 1.',
      ),
      (
        ChronicleEvent.volcanoSmoke,
        {},
        'The volcano is smoking.',
        'Вулкан задымил.',
      ),
      (
        ChronicleEvent.volcanoErupted,
        {'trees': '75', 'animals': '2'},
        'The volcano awoke. Trees burnt by lava and fire: 75; animals '
            'killed: 2.',
        'Вулкан проснулся: лава и огонь сожгли деревьев — 75, погибло '
            'зверей — 2.',
      ),
      (
        ChronicleEvent.ashFell,
        {},
        'Ash fell on the forest.',
        'Пепел лёг на лес.',
      ),
      (
        ChronicleEvent.crowded,
        {'species': 'wolf', 'count': '5'},
        'The land could not feed so many wolves: 5 died of sickness.',
        'Земля не прокормила всех: волки болели, пало — 5.',
      ),
      (
        ChronicleEvent.starved,
        {'species': 'wolf', 'count': '3'},
        'Prey ran short for the wolves; 3 starved.',
        'Добычи не хватило: волки голодали, умерло — 3.',
      ),
      (
        ChronicleEvent.leftForWater,
        {'species': 'wolf', 'count': '4'},
        'No water was left in reach of the wolves; 4 went off to look for '
            'it.',
        'Воды не стало: волки ушли её искать, всего — 4.',
      ),
      (
        ChronicleEvent.leftForLand,
        {'species': 'wolf', 'count': '2'},
        'People took all the ground of the wolves; 2 went off.',
        'Люди заняли всю землю, где жили волки: ушло — 2.',
      ),
      (
        ChronicleEvent.forestThick,
        {'trees': '41'},
        'The forest grew too thick: 41 trees sickened and dried.',
        'Лес загустел: деревья болели, усохло — 41.',
      ),
      (
        ChronicleEvent.century,
        {'forest': '37', 'animals': '212'},
        'A hundred years went by: forest covers 37% of the land; animals: '
            '212.',
        'Прошло сто лет: лес на 37 % суши, зверей — 212.',
      ),
      // Written before fires had causes: lightning's.
      (
        ChronicleEvent.forestFire,
        {'trees': '412', 'animals': '9'},
        'Lightning set the forest alight. Trees burnt: 412; animals killed '
            'by the fire: 9.',
        'Молния подожгла лес: сгорело деревьев — 412, в огне погибло '
            'зверей — 9.',
      ),
    ];
    for (final (event, args, english, russian) in lines) {
      expect(_line(event, args, en), english, reason: '$event $args');
      expect(_line(event, args, ru), russian, reason: '$event $args');
    }
  });

  test("people's lines read in both languages", () {
    final en = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));
    const lines = <(ChronicleEvent, Map<String, String>, String, String)>[
      (
        ChronicleEvent.peopleCame,
        {'count': '7'},
        'People came: 7.',
        'Пришли люди: 7.',
      ),
      (
        ChronicleEvent.newPeopleCame,
        {'count': '6'},
        'New people came: 6.',
        'Пришли новые люди: 6.',
      ),
      (
        ChronicleEvent.learnedPoison,
        {'name': 'Туня', 'she': 'true', 'food': 'berries', 'sort': 'red'},
        'Туня learnt that red berries are poisonous.',
        'Туня узнала, что красные ягоды ядовиты.',
      ),
      (
        ChronicleEvent.learnedPoison,
        {
          'name': 'Милагор',
          'she': 'false',
          'food': 'mushrooms',
          'sort': 'redCap',
        },
        'Милагор learnt that red-capped mushrooms are poisonous.',
        'Милагор узнал, что грибы с красной шляпкой ядовиты.',
      ),
      (
        ChronicleEvent.learnedPoison,
        {'name': 'Боя', 'she': 'true', 'food': 'mushrooms', 'sort': 'spotted'},
        'Боя learnt that spotted mushrooms are poisonous.',
        'Боя узнала, что пятнистые грибы ядовиты.',
      ),
      (
        ChronicleEvent.learnedDanger,
        {'name': 'Туня', 'she': 'true', 'species': 'leopard'},
        'Туня was the first to learn that leopards are dangerous, and lived.',
        'Туня первой узнала, что леопарды опасны, и выжила.',
      ),
      (
        ChronicleEvent.learnedDanger,
        {'name': 'Милагор', 'she': 'false', 'species': 'wolf'},
        'Милагор was the first to learn that wolves are dangerous, and lived.',
        'Милагор первым узнал, что волки опасны, и выжил.',
      ),
      (
        ChronicleEvent.firstHunt,
        {'name': 'Боя', 'others': '3', 'species': 'boar'},
        'Боя and 3 more took wild boar for the first time.',
        'Боя и ещё 3 впервые добыли: кабаны.',
      ),
      (
        ChronicleEvent.learnedStone,
        {},
        'The tribe learnt to knap stone.',
        'Племя научилось оббивать камень.',
      ),
      (
        ChronicleEvent.learnedVessels,
        {},
        'The tribe learnt to make vessels of stomachs and bladders.',
        'Племя научилось делать сосуды из желудков и пузырей.',
      ),
      (
        ChronicleEvent.learnedShelter,
        {},
        'The tribe learnt to build dwellings.',
        'Племя научилось ставить жилища.',
      ),
      (
        ChronicleEvent.learnedFire,
        {'blaze': 'false'},
        'The tribe learnt to make fire.',
        'Племя научилось добывать огонь.',
      ),
      (
        ChronicleEvent.learnedFire,
        {'blaze': 'true'},
        'The tribe learnt to make fire, taking it from a wildfire.',
        'Племя научилось добывать огонь, взяв его у пожара.',
      ),
      (
        ChronicleEvent.learnedWell,
        {},
        'The tribe learnt to dig wells.',
        'Племя научилось копать колодцы.',
      ),
      (
        ChronicleEvent.learnedRaft,
        {},
        'The tribe learnt to tie rafts.',
        'Племя научилось вязать плоты.',
      ),
      (
        ChronicleEvent.tiedRaft,
        {'water': 'river'},
        'The tribe tied a raft across the river.',
        'Племя связало плот через реку.',
      ),
      (
        ChronicleEvent.tiedRaft,
        {'water': 'lake'},
        'The tribe tied a raft across the lake.',
        'Племя связало плот через озеро.',
      ),
      (
        ChronicleEvent.tiedRaft,
        {'water': 'sea'},
        'The tribe tied a raft across the strait.',
        'Племя связало плот через пролив.',
      ),
      (
        ChronicleEvent.crossedRaft,
        {},
        'The tribe crossed over on its raft to an island.',
        'Племя переправилось на плоту на остров.',
      ),
      (
        ChronicleEvent.dugWell,
        {},
        'The tribe dug a well and found water.',
        'Племя выкопало колодец и нашло воду.',
      ),
      (
        ChronicleEvent.dryPit,
        {},
        'The tribe dug for water and found none.',
        'Племя копало колодец, но воды не нашло.',
      ),
      (
        ChronicleEvent.learnedQuarry,
        {},
        'The tribe learnt to quarry stone.',
        'Племя научилось ломать камень.',
      ),
      (
        ChronicleEvent.builtStoneHouse,
        {},
        'The tribe built a stone house.',
        'Племя построило каменный дом.',
      ),
      (
        ChronicleEvent.foundOre,
        {'ore': 'copper'},
        'The tribe found copper in its quarry.',
        'Племя нашло медь в каменоломне.',
      ),
      (
        ChronicleEvent.foundOre,
        {'ore': 'salt'},
        'The tribe found salt in its quarry.',
        'Племя нашло соль в каменоломне.',
      ),
      (
        ChronicleEvent.foundOre,
        {'ore': 'sulfur'},
        'The tribe found sulfur in its quarry.',
        'Племя нашло серу в каменоломне.',
      ),
      (
        ChronicleEvent.settled,
        {},
        'The tribe founded a settlement.',
        'Племя основало поселение.',
      ),
      (
        ChronicleEvent.learnedFence,
        {'species': 'wolf'},
        'The tribe learnt to fence its settlements after wolves killed one '
            'of its own by the camp.',
        'Племя научилось огораживать поселения: волки убили человека '
            'у стоянки.',
      ),
      (
        ChronicleEvent.tribeMoved,
        {},
        'The tribe moved its camp to a new place.',
        'Племя перенесло стоянку на новое место.',
      ),
      (
        ChronicleEvent.tribeDied,
        {'year': '20'},
        'The tribe died out.',
        'Племя погибло.',
      ),
      (
        ChronicleEvent.tribeSplit,
        {'tribe': 'Аба', 'count': '10', 'newTribe': 'Куна'},
        'The tribe Аба split: 10 left for new land and called themselves the '
            'tribe Куна.',
        'Племя Аба разделилось: 10 ушли на новую землю и назвались племенем '
            'Куна.',
      ),
      (
        ChronicleEvent.learnedPoison,
        {
          'name': 'Туня',
          'she': 'true',
          'food': 'roots',
          'sort': '0',
          'tribe': 'Аба',
        },
        'Туня of the tribe Аба learnt that roots are poisonous.',
        'Туня из племени Аба узнала, что коренья ядовиты.',
      ),
      (
        ChronicleEvent.learnedDanger,
        {'name': 'Милагор', 'she': 'false', 'species': 'wolf', 'tribe': 'Аба'},
        'Милагор of the tribe Аба was the first to learn that wolves are '
            'dangerous, and lived.',
        'Милагор из племени Аба первым узнал, что волки опасны, и выжил.',
      ),
      (
        ChronicleEvent.firstHunt,
        {'name': 'Боя', 'others': '3', 'species': 'boar', 'tribe': 'Аба'},
        'Боя of the tribe Аба and 3 more took wild boar for the first time.',
        'Боя из племени Аба и ещё 3 впервые добыли: кабаны.',
      ),
      (
        ChronicleEvent.learnedStone,
        {'tribe': 'Аба'},
        'The tribe Аба learnt to knap stone.',
        'Племя Аба научилось оббивать камень.',
      ),
      (
        ChronicleEvent.learnedVessels,
        {'tribe': 'Аба'},
        'The tribe Аба learnt to make vessels of stomachs and bladders.',
        'Племя Аба научилось делать сосуды из желудков и пузырей.',
      ),
      (
        ChronicleEvent.learnedShelter,
        {'tribe': 'Аба'},
        'The tribe Аба learnt to build dwellings.',
        'Племя Аба научилось ставить жилища.',
      ),
      (
        ChronicleEvent.learnedFire,
        {'blaze': 'false', 'tribe': 'Аба'},
        'The tribe Аба learnt to make fire.',
        'Племя Аба научилось добывать огонь.',
      ),
      (
        ChronicleEvent.learnedFire,
        {'blaze': 'true', 'tribe': 'Аба'},
        'The tribe Аба learnt to make fire, taking it from a wildfire.',
        'Племя Аба научилось добывать огонь, взяв его у пожара.',
      ),
      (
        ChronicleEvent.learnedWell,
        {'tribe': 'Аба'},
        'The tribe Аба learnt to dig wells.',
        'Племя Аба научилось копать колодцы.',
      ),
      (
        ChronicleEvent.learnedRaft,
        {'tribe': 'Аба'},
        'The tribe Аба learnt to tie rafts.',
        'Племя Аба научилось вязать плоты.',
      ),
      (
        ChronicleEvent.tiedRaft,
        {'water': 'lake', 'tribe': 'Аба'},
        'The tribe Аба tied a raft across the lake.',
        'Племя Аба связало плот через озеро.',
      ),
      (
        ChronicleEvent.crossedRaft,
        {'tribe': 'Аба'},
        'The tribe Аба crossed over on its raft to an island.',
        'Племя Аба переправилось на плоту на остров.',
      ),
      (
        ChronicleEvent.dugWell,
        {'tribe': 'Аба'},
        'The tribe Аба dug a well and found water.',
        'Племя Аба выкопало колодец и нашло воду.',
      ),
      (
        ChronicleEvent.dryPit,
        {'tribe': 'Аба'},
        'The tribe Аба dug for water and found none.',
        'Племя Аба копало колодец, но воды не нашло.',
      ),
      (
        ChronicleEvent.learnedQuarry,
        {'tribe': 'Аба'},
        'The tribe Аба learnt to quarry stone.',
        'Племя Аба научилось ломать камень.',
      ),
      (
        ChronicleEvent.builtStoneHouse,
        {'tribe': 'Аба'},
        'The tribe Аба built a stone house.',
        'Племя Аба построило каменный дом.',
      ),
      (
        ChronicleEvent.foundOre,
        {'ore': 'iron', 'tribe': 'Аба'},
        'The tribe Аба found iron in its quarry.',
        'Племя Аба нашло железо в каменоломне.',
      ),
      (
        ChronicleEvent.settled,
        {'tribe': 'Аба'},
        'The tribe Аба founded a settlement.',
        'Племя Аба основало поселение.',
      ),
      (
        ChronicleEvent.learnedFence,
        {'species': 'brownBear', 'tribe': 'Аба'},
        'The tribe Аба learnt to fence its settlements after brown bears '
            'killed one of its own by the camp.',
        'Племя Аба научилось огораживать поселения: медведи убили '
            'человека у стоянки.',
      ),
      (
        ChronicleEvent.settlementEmptied,
        {'tribe': 'Аба'},
        'The settlement of the tribe Аба was left empty.',
        'Поселение племени Аба опустело.',
      ),
      (
        ChronicleEvent.tribeMoved,
        {'tribe': 'Аба'},
        'The tribe Аба moved its camp to a new place.',
        'Племя Аба перенесло стоянку на новое место.',
      ),
      (
        ChronicleEvent.tribeDied,
        {'year': '20', 'tribe': 'Аба'},
        'The tribe Аба died out.',
        'Племя Аба погибло.',
      ),
    ];
    for (final (event, args, english, russian) in lines) {
      expect(_line(event, args, en), english, reason: '$event $args');
      expect(_line(event, args, ru), russian, reason: '$event $args');
    }
  });

  test('every food and every sort has a name of its own', () {
    for (final locale in const [Locale('en'), Locale('ru')]) {
      final words = lookupAppLocalizations(locale);
      final general = words.worldFood('no such food');
      final names = <String>{};
      for (final f in Food.values) {
        final name = words.worldFood(f.name);
        expect(name, isNot(general), reason: '$locale ${f.name}');
        expect(names.add(name), isTrue, reason: '$locale "$name"');
      }
      final sorted = <String>{};
      for (final s in Food.berries.sorts) {
        final name = words.worldFoodSortBerries(s);
        expect(name, isNot(words.worldFoodSortBerries('no such')));
        expect(sorted.add(name), isTrue, reason: '$locale "$name"');
      }
      for (final s in Food.mushrooms.sorts) {
        final name = words.worldFoodSortMushrooms(s);
        expect(name, isNot(words.worldFoodSortMushrooms('no such')));
        expect(sorted.add(name), isTrue, reason: '$locale "$name"');
      }
    }
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(
      [for (final s in Food.berries.sorts) ru.worldFoodSortBerries(s)],
      ['красные ягоды', 'чёрные ягоды', 'синие ягоды', 'белые ягоды'],
    );
    expect(
      [for (final s in Food.mushrooms.sorts) ru.worldFoodSortMushrooms(s)],
      [
        'грибы с красной шляпкой',
        'белые грибы',
        'бурые грибы',
        'жёлтые грибы',
        'пятнистые грибы',
      ],
    );
  });

  test('an eruption that built land says how much', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));
    const built = EruptionNote(75, 2, 12);
    expect(built.args, {'trees': '75', 'animals': '2', 'land': '12'});
    expect(
      _line(built.event, built.args, en),
      'The volcano awoke. Trees burnt by lava and fire: 75; animals '
      'killed: 2. Cells of new land lava built at the sea: 12.',
    );
    // A fan of one cell reads as well as one of many.
    const one = EruptionNote(75, 2, 1);
    expect(
      _line(one.event, one.args, en),
      'The volcano awoke. Trees burnt by lava and fire: 75; animals '
      'killed: 2. Cells of new land lava built at the sea: 1.',
    );
    expect(
      _line(built.event, built.args, ru),
      'Вулкан проснулся: лава и огонь сожгли деревьев — 75, погибло '
      'зверей — 2. Лава нарастила у моря новую сушу — клеток: 12.',
    );
    // No land built: no key, and the line is the one it always was.
    const none = EruptionNote(75, 2);
    expect(none.args, {'trees': '75', 'animals': '2'});
    expect(
      _line(none.event, none.args, en),
      'The volcano awoke. Trees burnt by lava and fire: 75; animals '
      'killed: 2.',
    );
    expect(
      _line(none.event, {...none.args, 'land': '0'}, ru),
      'Вулкан проснулся: лава и огонь сожгли деревьев — 75, погибло '
      'зверей — 2.',
    );
  });

  test('every kind has a name of its own', () {
    for (final locale in const [Locale('en'), Locale('ru')]) {
      final words = lookupAppLocalizations(locale);
      final general = words.worldSpeciesMany('no such kind');
      final names = <String, Species>{};
      for (final s in Species.values) {
        final name = words.worldSpeciesMany(s.name);
        expect(name, isNot(general), reason: '$locale ${s.name}');
        expect(names[name], isNull, reason: '$locale "$name": ${s.name}');
        names[name] = s;
      }
    }
    // The tiger lives in the jungle and the delta too, not by the Amur only.
    expect(
      lookupAppLocalizations(const Locale('ru')).worldSpeciesMany('tiger'),
      'тигры',
    );
    expect(
      lookupAppLocalizations(const Locale('en')).worldSpeciesMany('tiger'),
      'tigers',
    );
  });

  test('a kind the words do not know is told as animals', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));
    const args = {'species': 'dragon'};
    expect(
      _line(ChronicleEvent.speciesBack, args, en),
      'From beyond the edge, animals came back.',
    );
    expect(
      _line(ChronicleEvent.speciesBack, args, ru),
      'Из-за края снова пришли звери.',
    );
    expect(
      _line(ChronicleEvent.speciesBack, const {}, ru),
      'Из-за края снова пришли звери.',
    );
  });
}
