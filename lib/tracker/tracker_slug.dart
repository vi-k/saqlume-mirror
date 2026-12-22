/// The folder-name slug of a tracker task: its title transliterated,
/// lowercase and dashed, as the helper's `TrackerSlug.make` makes it for a
/// new task's folder.
library;

// Characters as Swift counts them. The package comes with Flutter and is
// reached through the widgets library, which exports it whole.
import 'package:flutter/widgets.dart' show StringCharacters;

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
  // The two letters of the table that have a decomposed form, a letter and
  // its mark: Swift's `Character` is the same letter either way.
  'и\u0306': 'y',
  'е\u0308': 'e',
};

final _kept = RegExp(r'^[a-z0-9]$');

/// Latin letters and digits stay, Cyrillic is transliterated, everything
/// else becomes a dash; dashes collapse and the ends are trimmed. The
/// result is at most [trackerSlugLongest] characters, cut at a word
/// boundary (a single longer word is cut hard). A title with nothing to
/// keep gives "". Read by the characters a reader sees, as Swift reads a
/// string (task 424): a letter with a mark of its own is one, a dash, not
/// the letter and a dash.
String trackerSlug(String title) {
  final raw = StringBuffer();
  // Swift lowers «İ» to «i» and its dot, one character and no Latin
  // letter; Dart to a bare «i».
  final lower = title.replaceAll('\u0130', 'i\u0307').toLowerCase();
  for (final letter in lower.characters) {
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
