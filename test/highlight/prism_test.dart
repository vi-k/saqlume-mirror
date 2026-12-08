import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/highlight/prism.dart';
import 'package:saqlume/highlight/prism_grammars.dart';

/// A token stream as `prism_cases.json` writes it: a string, or
/// `[type, [alias...], content]`.
Object? _plain(List<Object> stream) => [
  for (final item in stream)
    switch (item) {
      final String text => text,
      final PrismToken token => [
        token.type,
        token.alias,
        switch (token.content) {
          final List<Object> inner => _plain(inner),
          final other => other,
        },
      ],
      _ => throw StateError('$item'),
    },
];

void main() {
  final file = File('test/highlight/prism_cases.json.gz');
  final data = jsonDecode(
    utf8.decode(gzip.decode(file.readAsBytesSync())),
  ) as Map<String, Object?>;
  final cases = (data['cases']! as List).cast<Map<String, Object?>>();

  test('every language of languages.json has a grammar', () {
    final wanted = (jsonDecode(
      File('tool/prism/languages.json').readAsStringSync(),
    ) as List).cast<String>();
    expect(wanted.where((name) => prismLanguages[name] == null), isEmpty);
    expect(prismLanguages['js'], same(prismLanguages['javascript']));
  });

  test('pieces say where each token lies, the outermost first', () {
    const text = "var s = 'a\$b'; // done";
    final pieces = prismPieces(prismTokenize(text, prismLanguages['dart']!));
    final described = [
      for (final piece in pieces)
        (
          text.substring(piece.start, piece.end),
          [for (final token in piece.tokens) token.type].join(' > '),
        ),
    ];
    expect(described, [
      ('var', 'keyword'),
      ('=', 'operator'),
      ("'a", 'string-literal > string'),
      (r'$', 'string-literal > interpolation > punctuation'),
      ('b', 'string-literal > interpolation > expression'),
      ("'", 'string-literal > string'),
      (';', 'punctuation'),
      ('// done', 'comment'),
    ]);
  });

  group('cuts as Prism ${data['prism']} does', () {
    for (final each in cases) {
      final language = each['language']! as String;
      test('$language ${each['name']}', () {
        final tokens = prismTokenize(
          each['code']! as String,
          prismLanguages[language]!,
        );
        expect(_plain(tokens), each['tokens']);
      });
    }
  });
}
