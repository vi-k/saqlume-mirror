import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/session_heading.dart';

/// The heading over a session's words as the owner sets it: «нужны настройки
/// этой линии со всеми возможными параметрами, чтобы пользователь сам мог
/// выбрать» (2026-11-07).
void main() {
  const all = SessionHeadingPart.values;

  test('before the owner says anything, every part stands in its order', () {
    expect(SessionHeading.initial.shown, all);
    expect(SessionHeading.initial.exactTimes, isFalse);
  });

  test('a stored heading reads back as it was written', () {
    final heading = SessionHeading.initial
        .withShown(SessionHeadingPart.process, false)
        .moved(4, up: true)
        .withExactTimes(true);

    final read = SessionHeading.fromJson(heading.toJson());

    expect(read.parts, heading.parts);
    expect(read.exactTimes, isTrue);
    expect(read.parts[3], (part: SessionHeadingPart.branch, shown: true));
    expect(read.parts[2], (part: SessionHeadingPart.process, shown: false));
  });

  test('a part the store lacks stands where it stands at first; one it '
      'does not know, or names twice, is dropped', () {
    final read = SessionHeading.fromJson({
      'parts': [
        {'part': 'branch', 'shown': false},
        {'part': 'weather', 'shown': true},
        {'part': 'branch', 'shown': true},
        {'part': 'state', 'shown': true},
      ],
    });

    expect(
      [for (final choice in read.parts) choice.part],
      [
        SessionHeadingPart.branch,
        SessionHeadingPart.conversation,
        SessionHeadingPart.process,
        SessionHeadingPart.folder,
        SessionHeadingPart.state,
        SessionHeadingPart.pushed,
        SessionHeadingPart.againstMain,
        SessionHeadingPart.context,
      ],
    );
    expect(read.parts.first.shown, isFalse);
  });

  test('anything else reads as the first heading', () {
    expect(SessionHeading.fromJson(null).shown, all);
    expect(SessionHeading.fromJson('state').shown, all);
    expect(SessionHeading.fromJson({'parts': 3}).shown, all);
  });

  test('a move past either end changes nothing', () {
    final heading = SessionHeading.initial;
    expect(identical(heading.moved(0, up: true), heading), isTrue);
    expect(
      identical(heading.moved(all.length - 1, up: false), heading),
      isTrue,
    );
    expect(heading.moved(0, up: false).parts.first.part, all[1]);
  });
}
