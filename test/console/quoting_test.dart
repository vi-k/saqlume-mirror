import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/chosen_ways.dart';
import 'package:saqlume/console/conversation_view.dart'
    show conversationLinesBroken;
import 'package:saqlume/console/quoting.dart';
import 'package:saqlume/markdown/md_grid_view.dart' show QuotePlace;

/// A quote in the owner's words (task 646): put into a field and left out
/// where their own are shown.
void main() {
  test('a quote goes after what is written, a blank line on either side', () {
    expect(quotedInto('', '> раз'), '> раз\n\n');
    expect(quotedInto(' \n', '> раз'), '> раз\n\n');
    expect(quotedInto('смотри', '> раз'), 'смотри\n\n> раз\n\n');
    expect(quotedInto('смотри\n\n\n', '> раз'), 'смотри\n\n> раз\n\n');
    expect(
      quotedInto(quotedInto('', '> раз'), '> два'),
      '> раз\n\n> два\n\n',
      reason: 'two quotes are two',
    );
    expect(
      quotedInto('```\nкод', '> раз'),
      '```\nкод\n```\n\n> раз\n\n',
      reason: 'or the quote would be code',
    );
    expect(
      quotedInto('```echo hi```', '> раз'),
      '```echo hi```\n\n> раз\n\n',
      reason: 'code in a line leaves nothing open',
    );
    expect(
      quotedInto('```\r\nкод\r\n```', '> раз'),
      '```\r\nкод\r\n```\n\n> раз\n\n',
      reason: "nor does a block pasted with Windows' ends",
    );
  });

  test("the owner's own words are read without their quotes", () {
    for (final (text, own) in [
      ('просто слова', 'просто слова'),
      ('> раз\n\nпочини', 'почини'),
      ('починил?\n\n> раз\n> два\n\nа тут?', 'починил?\n\n\nа тут?'),
      ('> раз\n> два', '> раз\n> два'),
      ('a > b', 'a > b'),
      ('   > раз\nсвоё', 'своё'),
      ('    > раз', '    > раз'),
      ('вывод:\n```\n> raz\n```\n> раз', 'вывод:\n```\n> raz\n```'),
      ('````\n```dart\n````\n> раз', '````\n```dart\n````'),
      ('```код```\n> раз', '```код```'),
    ]) {
      expect(withoutQuotes(text), own, reason: text);
    }
  });

  // The review of task 646, finding 7: a command copied of a sent quote had
  // two spaces after its `\`.
  test('the lines of code are not broken, in a quote too', () {
    for (final code in [
      '> ```\n> curl \\\n>   -s url\n> ```',
      '```\ncurl \\\n  -s url\n```',
      '````\n```dart\na\n````',
    ]) {
      expect(conversationLinesBroken(code), code);
    }
    expect(
      conversationLinesBroken('> ```\n> a\nсвои\nслова\n```x```\nещё'),
      '> ```\n> a\nсвои  \nслова  \n```x```  \nещё',
      reason: 'the block ends with its quote',
    );
  });

  test('a quote goes to the prompt that offered last', () {
    final ways = ChosenWays();
    expect(ways.quoteFor('s'), isNull);
    final took = <String>[];
    QuotePlace one() => QuotePlace((quote) => took.add('first $quote'));
    QuotePlace other() => QuotePlace((quote) => took.add('second $quote'));
    ways
      ..offerQuotes('s', one)
      ..offerQuotes('s', other)
      ..withdrawQuotes('s', one);
    ways.quoteFor('s')!.take!('> раз');
    expect(took, ['second > раз']);
    ways.withdrawQuotes('s', other);
    expect(ways.quoteFor('s'), isNull);
  });
}
