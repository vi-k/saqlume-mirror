import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_cuts.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_layout.dart';

/// [text], a mark a letter, cut where a line of a table's cell may begin:
/// «|» between words written without a space, «¦» between a word's parts.
String _cut(String text) {
  final runes = text.runes.toList();
  final starts = <int>[0];
  for (final rune in runes) {
    starts.add(starts.last + (rune > 0xFFFF ? 2 : 1));
  }
  final cuts = mdCuts(text, starts, [for (final _ in runes) 1]);
  return [
    for (final (i, rune) in runes.indexed)
      '${switch (cuts[i]) {
        MdCut.word => '|',
        MdCut.part => '¦',
        _ => '',
      }}${String.fromCharCode(rune)}',
  ].join();
}

void main() {
  test('a word of letters is never cut, however long', () {
    for (final word in [
      'Donaudampfschifffahrtsgesellschaft',
      'достопримечательностями',
      'epäjärjestelmällisyydelläänsäkään',
      'two words',
      // Korean writes spaces.
      '데이터베이스 연결',
    ]) {
      expect(_cut(word), word);
    }
  });

  test('a path and a name are cut after their signs', () {
    expect(
      _cut('lib/markdown/md_grid_view.dart'),
      'lib/¦markdown/¦md_¦grid_¦view.¦dart',
    );
    expect(_cut('кое-как'), 'кое-¦как');
    expect(_cut('a::b'), 'a::¦b', reason: 'after the last of the signs');
    expect(_cut('name=value&x'), 'name=¦value&¦x');
  });

  test('a sign that begins a word, or ends it, cuts nothing', () {
    for (final word in ['--flag', '/usr', '.git', '«слово».', 'a…', '-1']) {
      expect(_cut(word), word);
    }
    expect(_cut('--dry-run'), '--dry-¦run');
  });

  test('a number, a date, a time and a version stay whole', () {
    for (final word in [
      '1,234.56',
      '2026-12-23',
      '12:05',
      '3.14.0',
      // Arabic, Persian and Hindi digits.
      '٢٠٢٦-١٢-٢٣',
      '۲۰۲۶/۱۲/۲۳',
      '१२:०५',
    ]) {
      expect(_cut(word), word);
    }
    expect(_cut('2026-12-23-wide'), '2026-12-23-¦wide');
  });

  test('Chinese and Japanese are cut between characters, but not from the '
      'sign they stand with', () {
    expect(_cut('你好，世界。'), '你|好，|世|界。');
    expect(_cut('（注）文'), '（注）|文');
    expect(_cut('データ'), 'デー|タ');
    expect(_cut('用Dart写'), '用|Dart|写');
  });

  test('Thai is cut between its words, by the dictionary', () {
    final cut = _cut('ภาษาไทยเป็นภาษาที่สวยงาม');
    expect(cut.split('|'), hasLength(greaterThan(3)));
    expect(cut.split('|'), contains('ภาษา'));
    expect(cut, isNot(contains('¦')));
  });

  test('a table keeps the words of any writing whole', () {
    const words = ['Verantwortlichkeit', 'ответственность', 'ภาษา'];
    final doc = MdLayout(
      MdDoc.parse('| ${words.join(' | ')} |\n|---|---|---|\n| a b | c | d |'),
      look: MdLook.text,
      columns: 30,
    );
    final text = [for (var i = 0; i < doc.lineCount; i++) doc.line(i).text]
        .join('\n');
    for (final word in words) {
      expect(text, contains(word));
    }
  });
}
