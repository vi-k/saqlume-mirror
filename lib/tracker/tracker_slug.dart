/// The folder-name slug of a tracker task: its title transliterated,
/// lowercase and dashed, as the helper's `TrackerSlug.make` makes it for a
/// new task's folder.
library;

/// The most characters a slug has.
const trackerSlugLongest = 40;

const _table = {
  'а': 'a',
  'б': 'b',
  'в': 'v',
  'г': 'g',
  'д': 'd',
  'е': 'e',
  'ё': 'e',
  'ж': 'zh',
  'з': 'z',
  'и': 'i',
  'й': 'y',
  'к': 'k',
  'л': 'l',
  'м': 'm',
  'н': 'n',
  'о': 'o',
  'п': 'p',
  'р': 'r',
  'с': 's',
  'т': 't',
  'у': 'u',
  'ф': 'f',
  'х': 'kh',
  'ц': 'ts',
  'ч': 'ch',
  'ш': 'sh',
  'щ': 'shch',
  'ъ': '',
  'ы': 'y',
  'ь': '',
  'э': 'e',
  'ю': 'yu',
  'я': 'ya',
};

final _kept = RegExp('[a-z0-9]');

/// Latin letters and digits stay, Cyrillic is transliterated, everything
/// else becomes a dash; dashes collapse and the ends are trimmed. The
/// result is at most [trackerSlugLongest] characters, cut at a word
/// boundary (a single longer word is cut hard). A title with nothing to
/// keep gives "".
String trackerSlug(String title) {
  final raw = StringBuffer();
  for (final character in title.toLowerCase().runes) {
    final letter = String.fromCharCode(character);
    if (_table[letter] case final mapped?) {
      raw.write(mapped);
    } else if (_kept.hasMatch(letter)) {
      raw.write(letter);
    } else {
      raw.write('-');
    }
  }
  var slug = '';
  for (final word in raw.toString().split('-')) {
    if (word.isEmpty) continue;
    final candidate = slug.isEmpty ? word : '$slug-$word';
    if (candidate.length > trackerSlugLongest) {
      if (slug.isEmpty) slug = word.substring(0, trackerSlugLongest);
      break;
    }
    slug = candidate;
  }
  return slug;
}

/// The name of folder [folder] after its number: `feed` of `14-feed` and
/// of `3-epic/14-feed`, "" of `14`.
String trackerSlugOf(String folder) {
  final name = folder.substring(folder.lastIndexOf('/') + 1);
  final dash = name.indexOf('-');
  return dash < 0 ? '' : name.substring(dash + 1);
}
