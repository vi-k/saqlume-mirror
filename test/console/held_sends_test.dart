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

  // Task 647: Return right after a remark, its frame not drawn yet.
  group('a prompt whose pictures are being drawn', () {
    HeldSend drawing(String name) => HeldSend(
      kind: HeldKind.prompt,
      text: name,
      images: const ['old'],
      drawing: true,
      go: () => said.add('go $name'),
      back: () => said.add('back $name'),
    );

    test('goes at its time once they are, what was sent after it behind '
        'it', () {
      fakeAsync((time) {
        final book = HeldSends(delay: Duration.zero);
        final first = drawing('first');
        book
          ..hold('s', first)
          ..hold('s', send('second'));
        time.elapse(const Duration(seconds: 5));
        expect(said, isEmpty);
        expect(book.stateOf(first), HeldState.counting);
        book
          ..rename('s', 'row')
          ..drawn(first, ['new']);
        expect(first.images, ['new']);
        expect(said, ['go first', 'go second']);
        expect(book.holds('row'), isFalse);
      });
    });

    test('drawn before its time, waits for it', () {
      fakeAsync((time) {
        final book = HeldSends();
        final first = drawing('first');
        book
          ..hold('s', first)
          ..drawn(first, ['new']);
        expect(said, isEmpty);
        time.elapse(heldSendDelay);
        expect(said, ['go first']);
      });
    });

    test('comes back where they cannot be, and lets the next go', () {
      fakeAsync((time) {
        final book = HeldSends(delay: Duration.zero);
        final first = drawing('first');
        book
          ..hold('s', first)
          ..hold('s', send('second'));
        expect(book.giveBack(first), isTrue);
        expect(said, ['back first', 'go second']);
        expect(book.giveBack(first), isFalse);
        book.drawn(first, ['new']);
        expect(said, hasLength(2));
      });
    });
  });

  // A launch's row became the helper's row of it (task 384): its sends
  // go on held for the row, due at their time, and Esc there takes them.
  // Task 572: a prompt given for the row of a session unloaded is typed
  // once it is up, by then another row's.
  test('a session renamed is asked of its compaction by either name', () {
    final sends = HeldSends()
      ..rename('unloaded', 'process')
      ..compacting({'process'});
    expect(sends.compactingNow('unloaded'), isTrue);
    expect(sends.compactingNow('process'), isTrue);
    sends.rename('process', 'unloaded');
    expect(sends.compactingNow('process'), isFalse, reason: 'and back');
    sends.dispose();
  });

  // The review of task 572, round 2, finding 3: unloaded once more, the
  // session stands as the same row, which still leads to its last process.
  test('a prompt held for a session coming up a second time is found', () {
    final sends = HeldSends()..rename('unloaded', 'process');
    final before = pressTurn();
    sends.hold('unloaded', send('a'));
    expect(sends.heldBefore('unloaded', before), isFalse);
    expect(sends.heldBefore('unloaded', pressTurn()), isTrue);
    expect(sends.heldBefore('unloaded'), isTrue, reason: 'any of them');
    expect(sends.heldBefore('process'), isFalse);
    expect(sends.undoAll('unloaded'), isTrue);
    expect(sends.heldBefore('unloaded'), isFalse);
    sends.dispose();
  });

  test('rename holds the sends for the new key, due as they were', () {
    fakeAsync((time) {
      final book = HeldSends()..hold('launch:1', send('a'));
      time.elapse(const Duration(seconds: 1));
      book
        ..hold('row', send('own'))
        ..rename('launch:1', 'row');
      expect(book.holds('launch:1'), isFalse);
      expect(book.of('row').map((send) => send.text), ['own', 'a']);
      time.elapse(heldSendDelay - const Duration(seconds: 1));
      expect(said, ['go a'], reason: 'at its own time, not anew');
      expect(book.holds('row'), isTrue);
      expect(book.undoAll('row'), isTrue);
      expect(said, ['go a', 'back own']);

      said.clear();
      book
        ..hold('launch:2', send('b'))
        ..rename('launch:2', 'row');
      expect(book.undoAll('row'), isTrue);
      time.elapse(const Duration(seconds: 10));
      expect(said, ['back b'], reason: 'taken back by the new key');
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

  test('each countdown keeps its thirds when the setting changes', () {
    fakeAsync((time) {
      final start = DateTime.utc(2026, 12, 14);
      final book = HeldSends(
        delay: const Duration(seconds: 1),
        clock: () => start.add(time.elapsed),
      );
      final held = send('a');
      book.hold('s', held);
      book.delay = Duration.zero;
      expect(held.due, start.add(const Duration(seconds: 1)));
      expect(held.step, const Duration(microseconds: 333333));
      expect(book.stateOf(held), HeldState.counting);
      expect(held.digit(start), 3);
      expect(held.digit(start.add(const Duration(milliseconds: 333))), 3);
      expect(held.digit(start.add(const Duration(milliseconds: 334))), 2);
      expect(held.digit(start.add(const Duration(milliseconds: 667))), 1);
      expect(held.digit(held.due), 1);
      time.elapse(const Duration(seconds: 1));
      expect(book.stateOf(held), isNull);
      expect(said, ['go a']);
    });
  });

  test('undoAll returns the session in reverse including a waiting prompt', () {
    fakeAsync((time) {
      final first = send('a');
      final book = HeldSends(delay: Duration.zero)
        ..compacting({'s', 't'})
        ..hold('s', first)
        ..hold('t', send('other'))
        ..delay = heldSendDelay
        ..hold('s', send('b', kind: HeldKind.picker))
        ..hold('s', send('c', kind: HeldKind.offer));
      expect(first.step, Duration.zero);
      expect(book.stateOf(first), HeldState.waiting);
      expect(book.undoAll('s'), isTrue);
      expect(book.undoAll('s'), isFalse);
      expect(book.stateOf(first), isNull);
      expect(book.waits('t'), isTrue);
      expect(said, ['back c', 'back b', 'back a']);
      book.compacting({});
      time.elapse(heldSendDelay);
      expect(said, ['back c', 'back b', 'back a', 'go other']);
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

  group('the delay the owner chose (task 317)', () {
    test('at once, a send goes as it is held, never held', () {
      final book = HeldSends(delay: Duration.zero);
      final seen = <bool>[];
      book.addListener(() => seen.add(book.holds('s')));
      for (final kind in HeldKind.values) {
        book.hold('s', send(kind.name, kind: kind));
      }
      expect(said, ['go prompt', 'go picker', 'go offer']);
      expect(book.holds('s'), isFalse);
      expect(seen, [false, false, false]);
      expect(book.undoLast('s'), isFalse, reason: 'nothing to take back');
      expect(said, hasLength(3));
    });

    test('at once, a prompt in its compaction waits for its end all the '
        'same, and Esc takes it back meanwhile', () {
      final book = HeldSends(delay: Duration.zero)..compacting({'s'});
      book
        ..hold('s', send('a'))
        ..hold('s', send('b'))
        ..hold('s', send('c', kind: HeldKind.offer));
      expect(said, ['go c'], reason: 'only a prompt waits');
      expect(book.waits('s'), isTrue);
      expect(book.undoLast('s'), isTrue);
      expect(said, ['go c', 'back b']);
      book.compacting({});
      expect(said, ['go c', 'back b', 'go a']);
      expect(book.holds('s'), isFalse);
    });

    test('a second holds a second, and a change holds the sends after it', () {
      fakeAsync((time) {
        final book = HeldSends(delay: const Duration(seconds: 1))
          ..hold('s', send('a'));
        time.elapse(const Duration(milliseconds: 999));
        expect(said, isEmpty);
        time.elapse(const Duration(milliseconds: 1));
        expect(said, ['go a']);
        book.hold('s', send('b'));
        book.delay = Duration.zero;
        expect(said, ['go a'], reason: 'held before the change');
        book.hold('s', send('c'));
        expect(said, ['go a', 'go c']);
        time.elapse(const Duration(seconds: 1));
        expect(said, ['go a', 'go c', 'go b']);
      });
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

    // The review of task 318, round 1, finding 1: given in one go, Claude
    // Code's console refused the second, codex joined them under one Return.
    test('the prompts out of it go one by one, each once the one before '
        'it is typed', () {
      fakeAsync((time) {
        var typing = false;
        HeldSend typed(String name) => HeldSend(
          kind: HeldKind.prompt,
          text: name,
          busy: () => typing,
          go: () {
            said.add('go $name, ${typing ? 'refused' : 'typed'}');
            typing = true;
          },
          back: () => said.add('back $name'),
        );
        final book = HeldSends(clock: () => start.add(time.elapsed))
          ..compacting({'s'})
          ..hold('s', typed('a'))
          ..hold('s', typed('b'))
          ..hold('s', typed('c'));
        time.elapse(heldSendDelay);
        book.compacting({});
        expect(said, ['go a, typed']);
        expect(book.of('s').map((send) => send.text), ['b', 'c']);
        time.elapse(const Duration(seconds: 2));
        expect(said, ['go a, typed'], reason: 'while a is typed');
        typing = false;
        time.elapse(HeldSends.pace);
        expect(said, ['go a, typed', 'go b, typed']);
        typing = false;
        time.elapse(HeldSends.pace);
        expect(said, ['go a, typed', 'go b, typed', 'go c, typed']);
        expect(book.holds('s'), isFalse);
      });
    });

    // The review of task 318, round 2, finding 1: a prompt due once the
    // compaction ended went from its timer at once, past the queue.
    test(
      'a prompt due while the ones out of it still go joins their queue',
      () {
        fakeAsync((time) {
          var typing = false;
          HeldSend typed(String name) => HeldSend(
            kind: HeldKind.prompt,
            text: name,
            busy: () => typing,
            go: () {
              said.add('go $name, ${typing ? 'refused' : 'typed'}');
              typing = true;
            },
            back: () => said.add('back $name'),
          );
          final book = HeldSends(clock: () => start.add(time.elapsed))
            ..compacting({'s'})
            ..hold('s', typed('a'))
            ..hold('s', typed('b'));
          time.elapse(heldSendDelay - const Duration(seconds: 1));
          book.hold('s', typed('c'));
          time.elapse(const Duration(seconds: 1));
          book.compacting({});
          expect(said, ['go a, typed']);
          // c's time comes while a is typed.
          time.elapse(const Duration(seconds: 2));
          expect(said, ['go a, typed']);
          typing = false;
          time.elapse(HeldSends.pace);
          expect(said, ['go a, typed', 'go b, typed']);
          typing = false;
          time.elapse(HeldSends.pace);
          expect(said, ['go a, typed', 'go b, typed', 'go c, typed']);
          expect(book.holds('s'), isFalse);
          // With the queue gone, a prompt goes at its time again.
          typing = false;
          book.hold('s', typed('d'));
          time.elapse(heldSendDelay);
          expect(said.last, 'go d, typed');
        });
      },
    );

    test('a prompt due while the last one out of it is typed waits for it', () {
      // The review of task 318, round 3, finding 3.
      fakeAsync((time) {
        var typing = false;
        HeldSend typed(String name) => HeldSend(
          kind: HeldKind.prompt,
          text: name,
          busy: () => typing,
          go: () {
            said.add('go $name, ${typing ? 'refused' : 'typed'}');
            typing = true;
          },
          back: () => said.add('back $name'),
        );
        final book = HeldSends(clock: () => start.add(time.elapsed))
          ..compacting({'s'})
          ..hold('s', typed('a'));
        time.elapse(heldSendDelay);
        book.hold('s', typed('b'));
        time.elapse(heldSendDelay - const Duration(milliseconds: 300));
        book.compacting({});
        expect(said, ['go a, typed']);
        // b's time comes while a is typed.
        time.elapse(const Duration(seconds: 1));
        expect(said, ['go a, typed']);
        typing = false;
        time.elapse(HeldSends.pace);
        expect(said, ['go a, typed', 'go b, typed']);
        expect(book.holds('s'), isFalse);
      });
    });

    test('given again, a dropped prompt goes after the ones still waiting, '
        'one by one', () {
      fakeAsync((time) {
        var typing = false;
        HeldSend typed(String name) => HeldSend(
          kind: HeldKind.prompt,
          text: name,
          busy: () => typing,
          go: () {
            said.add('go $name');
            typing = true;
          },
          back: () => said.add('back $name'),
        );
        final book = HeldSends(clock: () => start.add(time.elapsed))
          ..compacting({'s'})
          ..hold('s', typed('waits'));
        time.elapse(heldSendDelay);
        book
          ..compacting({})
          ..again('s', [typed('x'), typed('y')]);
        expect(said, ['go waits']);
        typing = false;
        time.elapse(HeldSends.pace);
        expect(said, ['go waits', 'go x']);
        // A compaction again: nothing more goes until it ends.
        book.compacting({'s'});
        typing = false;
        time.elapse(const Duration(seconds: 5));
        expect(said, ['go waits', 'go x']);
        book.compacting({});
        expect(said, ['go waits', 'go x', 'go y']);
        // Quitting, nothing goes after.
        book.again('s', [typed('z')]);
        book.returnAll();
        typing = false;
        time.elapse(const Duration(seconds: 5));
        expect(said, ['go waits', 'go x', 'go y']);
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
