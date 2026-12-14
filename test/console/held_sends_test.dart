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

  group('the owner compaction (task 318)', () {
    final start = DateTime.utc(2026, 12, 14, 6, 9);

    test('a prompt due while it goes on waits for its end, in order', () {
      fakeAsync((time) {
        final book = HeldSends(clock: () => start.add(time.elapsed))
          ..compacting({'s'})
          ..hold('s', send('a'))
          ..hold('s', send('b'))
          ..hold('s', send('pick', kind: HeldKind.picker))
          ..hold('t', send('x'));
        time.elapse(heldSendDelay);
        expect(said, ['go pick', 'go x'], reason: 'a picker is not held');
        expect(book.of('s').map((send) => send.text), ['a', 'b']);
        expect(book.waits('s'), isTrue);
        time.elapse(const Duration(minutes: 5));
        expect(said, hasLength(2), reason: 'as long as it goes on');
        book.compacting({});
        expect(said, ['go pick', 'go x', 'go a', 'go b']);
        expect(book.holds('s'), isFalse);
        expect(book.waits('s'), isFalse);
      });
    });

    test('a prompt sent once it ended goes at its time', () {
      fakeAsync((time) {
        final book = HeldSends(clock: () => start.add(time.elapsed))
          ..compacting({'s'})
          ..hold('s', send('a'))
          ..compacting({});
        time.elapse(heldSendDelay);
        expect(said, ['go a']);
        expect(book.holds('s'), isFalse);
      });
    });

    test('Esc and the window quitting take back a prompt waiting', () {
      fakeAsync((time) {
        final book = HeldSends(clock: () => start.add(time.elapsed))
          ..compacting({'s'})
          ..hold('s', send('a'))
          ..hold('s', send('b'));
        time.elapse(const Duration(seconds: 10));
        expect(book.undoLast('s'), isTrue);
        expect(said, ['back b']);
        book.returnAll();
        expect(said, ['back b', 'back a']);
        book.compacting({});
        expect(said, hasLength(2), reason: 'nothing goes');
      });
    });

    test('a prompt gone is found by the compaction it went in, once', () {
      fakeAsync((time) {
        final book = HeldSends(clock: () => start.add(time.elapsed))
          ..hold('s', send('before'));
        time.elapse(heldSendDelay + const Duration(seconds: 1));
        final began = start.add(time.elapsed);
        book.hold('s', send('in'));
        book.hold('s', send('pick', kind: HeldKind.picker));
        time.elapse(heldSendDelay);
        final ended = start.add(time.elapsed);
        time.elapse(const Duration(seconds: 20));
        book.hold('s', send('after'));
        time.elapse(heldSendDelay);

        final gone = book.goneWithin('s', began, ended);
        expect(gone.map((each) => each.send.text), ['in']);
        expect(book.goneWithin('s', began, ended), isEmpty, reason: 'once');
        expect(book.goneWithin('t', began, ended), isEmpty);
        time.elapse(HeldSends.goneKept + const Duration(seconds: 1));
        expect(
          book.goneWithin('s', start, start.add(time.elapsed)),
          isEmpty,
          reason: 'kept no longer',
        );
      });
    });
  });
}
