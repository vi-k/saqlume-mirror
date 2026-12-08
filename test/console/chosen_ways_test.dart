import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/chosen_ways.dart';

void main() {
  final first = DateTime.utc(2026, 11, 29, 11);
  final later = DateTime.utc(2026, 11, 29, 12);

  test('a way chosen stays chosen in its own list', () {
    final ways = ChosenWays();
    ways.choose('s', 'да, собери', list: first);
    ways.choose('s', 'почини тесты', list: first);
    expect(ways.of('s', list: first), {'да, собери', 'почини тесты'});
    expect(ways.of('other', list: first), isEmpty);
  });

  // «не надо в новом списке отмечать серым то, что нажималось ранее, а не
  // сейчас. если вернула мне ту же подсказку, значит так надо» (the owner,
  // 2026-11-29).
  test('a later list starts with none chosen, the same way in it too', () {
    final ways = ChosenWays();
    ways.choose('s', 'да, собери', list: first);
    expect(ways.of('s', list: later), isEmpty);

    ways.choose('s', 'почини тесты', list: later);
    expect(ways.of('s', list: later), {'почини тесты'});
  });

  // «подсказки вносят текст в это поле» (the owner's task 74, 2026-12-03):
  // History's prompt takes the ways pressed on its page, and with none
  // offered they are not pressed.
  test("History's prompt takes the ways while it offers, none after", () {
    final ways = ChosenWays();
    final first = <String>[];
    final second = <String>[];
    void toFirst(String text, {required bool send}) => first.add(text);
    void toSecond(String text, {required bool send}) => second.add(text);

    expect(ways.takes('s'), isFalse);
    expect(ways.press('s', 'a', send: true), isFalse);
    ways.offer('s', toFirst);
    expect(ways.press('s', 'b', send: true), isTrue);
    ways.offer('s', toSecond);
    ways.withdraw('s', toFirst);
    expect(ways.press('s', 'c', send: true), isTrue, reason: 'offered since');
    expect(first, ['b']);
    expect(second, ['c']);

    ways.withdraw('s', toSecond);
    expect(ways.takes('s'), isFalse);
    expect(ways.press('s', 'd', send: true), isFalse);
  });

  test("a prompt written in History goes to the session's console", () {
    final ways = ChosenWays();
    final sent = <String>[];
    final dropped = <String>[];
    bool take(String text, {required void Function() onDropped}) {
      sent.add(text);
      onDropped();
      return true;
    }

    void drop(String text) => dropped.add(text);
    expect(
      ways.sendPrompt('s', 'a', onDropped: () => drop('a')),
      isFalse,
      reason: 'none takes it',
    );
    ways.offerPrompt('s', take);
    expect(ways.takesPrompt('s'), isTrue);
    expect(
      ways.sendPrompt('s', 'почини\nтесты', onDropped: () => drop('почини')),
      isTrue,
    );
    expect(ways.sendPrompt('other', 'b', onDropped: () => drop('b')), isFalse);
    ways.withdrawPrompt('s', take);
    expect(ways.sendPrompt('s', 'c', onDropped: () => drop('c')), isFalse);
    expect(sent, ['почини\nтесты']);
    expect(dropped, ['почини'], reason: "the console's to call");
  });
}
