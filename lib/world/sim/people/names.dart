import '../world_random.dart';

/// The first syllables of a name, each ending in a vowel.
const _first = [
  'А', 'Бо', 'Ве', 'Га', 'Да', 'За', 'И', 'Ка', 'Ле', //
  'Ми', 'Но', 'О', 'Ра', 'Се', 'Ту', 'У', 'Ха', 'Э', //
];

/// The syllables of the middle of a name of three.
const _middle = ['ла', 'ри', 'но', 'ве', 'ми', 'ра', 'ду', 'ле', 'ти', 'го'];

/// The last syllables of a woman's name, open on a vowel.
const _woman = ['ра', 'на', 'ла', 'ва', 'ша', 'та', 'да', 'ся', 'ня', 'я'];

/// The last syllables of a man's name, closed on a consonant.
const _man = [
  'тор', 'рам', 'вит', 'дан', 'гор', 'мир', //
  'лад', 'бор', 'сен', 'рок', 'тай', 'вел', //
];

/// How often a name has three syllables rather than two.
const _threeSyllables = 0.4;

/// How many names [personName] draws before it gives up looking for one
/// not [taken].
const _tries = 64;

/// A name for a new person, a woman's if [female], of two or three
/// syllables, in Russian, as the chronicle tells it: drawn from [r] until
/// it is none of [taken], or as the last of a few tries if every one was.
String personName(
  WorldRandom r, {
  required bool female,
  Set<String> taken = const {},
}) {
  var name = '';
  for (var k = 0; k < _tries; k++) {
    final first = _first[r.nextInt(_first.length)];
    final middle = r.next() < _threeSyllables
        ? _middle[r.nextInt(_middle.length)]
        : '';
    final ends = female ? _woman : _man;
    name = '$first$middle${ends[r.nextInt(ends.length)]}';
    if (!taken.contains(name)) break;
  }
  return name;
}

/// What a tribe's [id] is mixed with for the random its name is drawn
/// from, so that tribe 0 does not start the generator at 0.
const _tribeMix = 0x7F4A7C15;

/// The name of the tribe of [id], of two or three syllables, in Russian,
/// as the chronicle tells it: a first syllable and one or two of the
/// middle. It is drawn from a random of its own seeded from [id], never
/// from the people's, so that a tribe read from a world written before
/// tribes had names gets the name it would have got when it came. Drawn
/// again from the same random until it is none of [taken], or the last of
/// a few tries if every one was.
String tribeName(int id, {Set<String> taken = const {}}) {
  final r = WorldRandom(id ^ _tribeMix);
  var name = '';
  for (var k = 0; k < _tries; k++) {
    final first = _first[r.nextInt(_first.length)];
    final second = _middle[r.nextInt(_middle.length)];
    final third = r.next() < _threeSyllables
        ? _middle[r.nextInt(_middle.length)]
        : '';
    name = '$first$second$third';
    if (!taken.contains(name)) break;
  }
  return name;
}
