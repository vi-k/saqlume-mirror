import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/chosen_ways.dart';
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/sent_prompts.dart';
import 'package:saqlume/console/ways_blocked.dart';

/// «при нажатии на команду, блокировать все остальные подсказки. если
/// промпт не пустой, блокировать команды» (the owner's task 495).
void main() {
  test('a command is `!…` or a slash and a name; a path is none', () {
    for (final text in [
      '!ls',
      '! ls -la',
      '/clear',
      '/rename a name',
      '/plugin:my-skill_2 now',
      '/имя',
      '\n /clear\nand go on',
    ]) {
      expect(isCommand(text), isTrue, reason: text);
    }
    for (final text in [
      '',
      'go on',
      'go on\n/clear',
      '/Users/me/a.txt look',
      '/tmp/a',
      '/',
      '/ clear',
      '[Image #1] /clear',
    ]) {
      expect(isCommand(text), isFalse, reason: text);
    }
  });

  test('words block the commands, a command every way, nothing none', () {
    const none = <String>[];
    expect(WaysBlocked.by(none).blocks('/clear'), isFalse);
    expect(WaysBlocked.by(none).blocks('go on'), isFalse);
    expect(WaysBlocked.by(['go on']).blocks('/clear'), isTrue);
    expect(WaysBlocked.by(['go on']).blocks('show it'), isFalse);
    // Pictures alone.
    expect(WaysBlocked.by(['']).blocks('!ls'), isTrue);
    expect(WaysBlocked.by(['']).blocks('show it'), isFalse);
    expect(WaysBlocked.by(['/clear']).blocks('/rename a'), isTrue);
    expect(WaysBlocked.by(['go on', '/clear']).blocks('show it'), isTrue);
  });

  group('sent and not typed yet', () {
    tearDown(heldSends.forget);

    HeldSend send(
      String text, {
      HeldKind kind = HeldKind.prompt,
      bool Function()? untyped,
      void Function()? go,
    }) => HeldSend(
      kind: kind,
      text: text,
      go: go ?? () {},
      back: () {},
      untyped: untyped,
    );

    test('it blocks while it counts down, till Esc or its time', () {
      fakeAsync((time) {
        heldSends.hold('s', send('/rename a'));
        expect(waysBlocked('s'), WaysBlocked.all);
        expect(waysBlocked('other'), WaysBlocked.none);
        heldSends.undoAll('s');
        expect(waysBlocked('s'), WaysBlocked.none);
        heldSends.hold('s', send('go on'));
        expect(waysBlocked('s'), WaysBlocked.commands);
        time.elapse(heldSendDelay);
        expect(waysBlocked('s'), WaysBlocked.none);
      });
    });

    test('and while the console has not typed it, then says so', () {
      fakeAsync((time) {
        var untyped = true;
        heldSends.hold('s', send('/rename a', untyped: () => untyped));
        time.elapse(heldSendDelay);
        expect(heldSends.holds('s'), isFalse);
        expect(waysBlocked('s'), WaysBlocked.all);
        var told = 0;
        void hear() => told++;
        heldSends.addListener(hear);
        time.elapse(const Duration(seconds: 5));
        expect(waysBlocked('s'), WaysBlocked.all);
        expect(told, 0, reason: 'nothing changed');
        untyped = false;
        time.elapse(HeldSends.pace);
        expect(waysBlocked('s'), WaysBlocked.none);
        expect(told, 1);
        expect(time.pendingTimers, isEmpty);
        heldSends.removeListener(hear);
      });
    });

    test('with no delay too, and under the key its launch became', () {
      fakeAsync((time) {
        final book = HeldSends(delay: Duration.zero);
        var untyped = true;
        book
          ..hold('launch', send('/clear', untyped: () => untyped))
          ..rename('launch', 'row');
        expect(book.onTheWay('launch'), isEmpty);
        expect(book.onTheWay('row').single.text, '/clear');
        untyped = false;
        time.elapse(HeldSends.pace);
        expect(book.onTheWay('row'), isEmpty);
        expect(time.pendingTimers, isEmpty);
      });
    });

    test('and through a compaction', () {
      fakeAsync((time) {
        heldSends
          ..compacting({'s'})
          ..hold('s', send('/clear'));
        time.elapse(const Duration(minutes: 1));
        expect(waysBlocked('s'), WaysBlocked.all);
        heldSends.compacting(const {});
        time.flushMicrotasks();
        expect(waysBlocked('s'), WaysBlocked.none);
      });
    });

    test('an answer to a picker and a decision block nothing', () {
      fakeAsync((time) {
        heldSends
          ..hold('s', send('', kind: HeldKind.picker))
          ..hold('s', send('', kind: HeldKind.offer));
        expect(waysBlocked('s'), WaysBlocked.none);
        time.elapse(heldSendDelay);
      });
    });
  });

  test('a console that says only when it types is asked by that', () {
    TakePrompt bind() =>
        (text, {required images, required onDropped, onTakenBack, turn}) =>
            true;
    final ways = ChosenWays();
    ways.offerPrompt(
      's',
      bind,
      busy: () =>
          () => true,
    );
    expect(ways.bindUntyped('s')!(), isTrue);
    ways.offerPrompt(
      's',
      bind,
      busy: () =>
          () => false,
      untyped: () =>
          () => true,
    );
    expect(ways.bindUntyped('s')!(), isTrue);
    ways.offerPrompt('s', bind);
    expect(ways.bindUntyped('s'), isNull);
  });
}
