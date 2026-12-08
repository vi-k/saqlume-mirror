import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A page that spells its own words is a page that speaks one language.
///
/// Crude, and the only thing that catches a label added past the catalogue: the
/// compiler is happy either way, and the omission shows up as an English line in
/// the middle of a Russian page — which is exactly what a reader reports as a bug
/// and a writer never notices.
void main() {
  /// What is not a label. Kept explicit so an exception has to be admitted
  /// rather than slipped in: every entry here is a string the owner never reads.
  const allowed = <String>{
    // A name, not a word: it reads the same in every language and is the one
    // string the catalogue would only make harder to find.
    'saqlume',
    // What the wire calls things, quoted so a reader can match a line here with
    // a line in the protocol fixtures.
    'PID',
    // An environment variable, quoted the way the system spells it.
    'HOME',
    // Where macOS keeps application data. A path rather than a sentence: the
    // system spells it in English on a Russian Mac too, and a translated one
    // would send the owner looking for a directory that does not exist.
    '~/Library/Application Support/',
    // What the owner pastes into the chat with the bot, not what he reads. The
    // bot knows this one word and no translation of it, so a catalogue here
    // would hand him something that binds nothing.
    '/bind \${binding.displayCode}',
    // A font family, the key the Mac finds the font by: Settings asks for the
    // faces of the family the console's default is drawn in.
    'Menlo',
  };

  test('no page in either window spells its own words', () {
    final offenders = <String>[];
    // Two shapes, because the first guard only knew one and let twenty-one
    // labels through: a sentence that starts with a capital, and one that starts
    // lower-case but has a space in it. A route name or a payload key has
    // neither, which is what keeps this from crying wolf.
    final capitalised = RegExp(r"'[A-Z][^']{3,}'");
    final lowercaseProse = RegExp(r"'[a-z][^']*\s[^']*'");
    // A third shape, because the first two let three sentences through: both
    // require a letter immediately after the quote, and a fragment joined onto
    // the sentence before it starts with a space or an escaped newline instead.
    final joinedProse = RegExp(r"'(\\n| )+[A-Za-z][^']{6,}'");
    // A fourth shape, because the first three let three more through and the
    // owner read them on a Russian card: «105% of a core · 7 processes». All
    // three hid behind a substitution — `'${share} of a core'` starts with a
    // `$`, and `'process'` is one word with no space — so none of the shapes
    // above could see them. This one takes the literal, removes what the
    // substitutions will fill in, and asks whether what is left is still a
    // sentence: two or more words, one of them long enough to be a word rather
    // than a separator.
    final literal = RegExp(r"'[^'\n]*'");
    final substitution = RegExp(r'\$\{[^}]*\}|\$[A-Za-z_][A-Za-z0-9_]*');
    final word = RegExp(r'[A-Za-z]+');
    // Words separated by a space, not by anything else: `host_cpu_sustained`
    // and `../../l10n/app_localizations.dart` are made of words too, and
    // neither is a sentence anybody reads.
    final twoWords = RegExp(r'[A-Za-z]+ [A-Za-z]+');
    bool readsAsProse(String found) {
      final left = found
          .substring(1, found.length - 1)
          .replaceAll(substitution, ' ');
      if (!twoWords.hasMatch(left)) return false;
      return word
          .allMatches(left)
          .any((match) => match.group(0)!.length >= 3);
    }

    // A fifth shape, because the fourth needs two words left over and the owner
    // read one: «504 processes» under the processor tile. A substitution and a
    // single word is a sentence too — the substitution is the other half of it,
    // and there is no plural rule in a string that spells its own noun.
    //
    // What keeps this from crying wolf is the space. A key or a route built the
    // same way — `'stop-${session.id}'`, `'consumer-row-${name}'` — glues its
    // word to the substitution with a hyphen or nothing, and nobody reads it
    // anyway; a label puts a space there because that is where the eye needs one.
    const substitutionMark = '\u0001';
    final wordBesideSubstitution = RegExp(
      '$substitutionMark [A-Za-z]{3,}|[A-Za-z]{3,} $substitutionMark',
    );
    bool readsAsProseAroundSubstitution(String found) {
      final body = found.substring(1, found.length - 1);
      if (!substitution.hasMatch(body)) return false;
      return wordBesideSubstitution.hasMatch(
        body.replaceAll(substitution, substitutionMark),
      );
    }

    // Both windows, not only the dashboard: the panel is read in the same
    // language and by the same owner.
    for (final root in const ['lib/panel', 'lib/dashboard', 'lib/shared']) {
    for (final entity in Directory(root).listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      for (final line in entity.readAsLinesSync().asMap().entries) {
        final text = line.value.trimLeft();
        // Documentation is written for whoever reads the code, and the code is
        // read in English by whoever maintains it.
        if (text.startsWith('//')) continue;
        for (final match in [
          ...capitalised.allMatches(line.value),
          ...lowercaseProse.allMatches(line.value),
          ...joinedProse.allMatches(line.value),
          ...literal.allMatches(line.value).where(
            (match) => readsAsProse(match.group(0)!),
          ),
          ...literal.allMatches(line.value).where(
            (match) => readsAsProseAroundSubstitution(match.group(0)!),
          ),
        ]) {
          final found = match.group(0)!;
          if (allowed.contains(found.substring(1, found.length - 1))) continue;
          offenders.add('${entity.path}:${line.key + 1} $found');
        }
      }
    }
    }

    expect(
      offenders,
      isEmpty,
      reason: 'these words are spelled in the code instead of the catalogue',
    );
  });
}
