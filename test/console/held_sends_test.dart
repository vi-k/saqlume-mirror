import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/held_sends.dart';

void main() {
  late List<String> said;

  HeldSend send(String name, {HeldKind kind = HeldKind.prompt}) => HeldSend(
    kind: kind,
    text: name,
    go: () => said.add('go $name'),
    back: () => said.add('back $name'),
  );

  setUp(() => said = []);

  test('a send goes once its time comes, out of the book first', () {
    fakeAsync((time) {
      final book = HeldSends();
      final seen = <int>[];
      book.addListener(() => seen.add(book.of('s').length));
      book.hold(
        's',
        HeldSend(
          kind: HeldKind.prompt,
          go: () => said.add('go, held ${book.of('s').length}'),
          back: () => said.add('back'),
        ),
      );
      expect(book.holds('s'), isTrue);
      time.elapse(heldSendDelay - const Duration(milliseconds: 1));
      expect(said, isEmpty);
      time.elapse(const Duration(milliseconds: 1));
      expect(said, ['go, held 0']);
      expect(book.holds('s'), isFalse);
      expect(seen, [1, 0]);
      time.elapse(const Duration(seconds: 10));
      expect(said, ['go, held 0'], reason: 'once');
    });
  });

  test('undoLast puts back the last of the session alone', () {
    fakeAsync((time) {
      final book = HeldSends()
        ..hold('s', send('a'))
        ..hold('other', send('x'));
      time.elapse(const Duration(seconds: 1));
      book.hold('s', send('b'));
      book.hold('s', send('c', kind: HeldKind.picker));
      expect(book.undoLast('s'), isTrue);
      expect(said, ['back c']);
      expect(book.undoLast('s'), isTrue);
      expect(said, ['back c', 'back b']);
      expect(book.of('s').map((send) => send.text), ['a']);
      time.elapse(const Duration(seconds: 10));
      expect(said, ['back c', 'back b', 'go a', 'go x']);
      expect(book.undoLast('s'), isFalse, reason: 'none held');
      expect(said, hasLength(4));
    });
  });

  test('returnAll puts back everything, the last of each first', () {
    fakeAsync((time) {
      final book = HeldSends()
        ..hold('s', send('a'))
        ..hold('s', send('b'))
        ..hold('t', send('x'))
        ..returnAll();
      expect(said, ['back b', 'back a', 'back x']);
      expect(book.holds('s'), isFalse);
      expect(book.holds('t'), isFalse);
      time.elapse(const Duration(seconds: 10));
      expect(said, hasLength(3), reason: 'nothing goes');
    });
  });

  test('a picker and an offer held are found by their keys', () {
    fakeAsync((time) {
      final book = HeldSends()
        ..hold(
          's',
          HeldSend(kind: HeldKind.picker, picker: 'p1', go: () {}, back: () {}),
        )
        ..hold(
          's',
          HeldSend(
            kind: HeldKind.offer,
            offer: (task: 258, offer: 1),
            go: () {},
            back: () {},
          ),
        );
      expect(book.pickerOf('s', 'p1'), isNotNull);
      expect(book.pickerOf('s', 'p2'), isNull);
      expect(book.offerOf('s', (task: 258, offer: 1)), isNotNull);
      expect(book.offerOf('s', (task: 258, offer: 2)), isNull);
      time.elapse(heldSendDelay);
      expect(book.pickerOf('s', 'p1'), isNull);
    });
  });
}
