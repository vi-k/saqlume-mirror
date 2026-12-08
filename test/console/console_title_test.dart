import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/console_title.dart';

void main() {
  test('the spinner in front is not part of the name', () {
    expect(consoleTitleName('✳ kj'), 'kj');
    expect(consoleTitleName('⠂ TT-2375'), 'TT-2375');
    expect(consoleTitleName('⠐ что нового?'), 'что нового?');
  });

  test('a title without a spinner is its own name', () {
    expect(consoleTitleName('Claude Code'), 'Claude Code');
    expect(consoleTitleName('2026 plan'), '2026 plan');
  });

  test('a title with no letter or digit names nothing', () {
    expect(consoleTitleName(''), isNull);
    expect(consoleTitleName('✳ '), isNull);
  });
}
