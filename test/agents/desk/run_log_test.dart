import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/run_log.dart';

void main() {
  late Directory root;
  late String path;

  setUp(() {
    root = Directory.systemTemp.createTempSync('saqlume-run-log-');
    addTearDown(() => root.deleteSync(recursive: true));
    path = '${root.path}/run.log';
  });

  String text() => File(path).readAsStringSync();

  test('output under the head is written whole and as it comes', () async {
    final log = await RunLog.open(path, head: 16, tail: 8);

    log.add(utf8.encode('first\n'));
    log.add(utf8.encode('second\n'));
    await log.written;
    expect(text(), 'first\nsecond\n');

    await log.close();
    expect(text(), 'first\nsecond\n');
  });

  test('a little past the head is kept whole, with no line', () async {
    final log = await RunLog.open(path, head: 10, tail: 8);

    log.add(utf8.encode('0123456789abcde'));
    await log.close();

    expect(text(), '0123456789abcde');
  });

  test('a long output keeps its head, says what fell out and keeps its '
      'tail', () async {
    final log = await RunLog.open(path, head: 10, tail: 8);

    for (var i = 0; i < 100; i++) {
      log.add(utf8.encode('${i % 10}'));
    }
    log.add(utf8.encode('the-end!'));
    await log.close();

    // 108 bytes: 10 in the head, 8 in the tail, 90 left out.
    expect(
      text(),
      '0123456789\n[saqlume: 90 bytes of output left out]\nthe-end!',
    );
  });

  test('one chunk larger than head and tail together is cut the same '
      'way', () async {
    final log = await RunLog.open(path, head: 4, tail: 4);

    log.add(utf8.encode('headmiddle-middle-tail'));
    await log.close();

    expect(text(), 'head\n[saqlume: 14 bytes of output left out]\ntail');
  });

  test('a reader in the middle of a long run sees the head and a recent '
      'tail', () async {
    final log = await RunLog.open(path, head: 4, tail: 4);

    log.add(utf8.encode('head'));
    log.add(utf8.encode('aaaa'));
    log.add(utf8.encode('bbbb'));
    log.add(utf8.encode('cc'));
    await log.written;

    // `bbbb` filled a tail since the last one was written; `cc` waits.
    expect(text(), 'head\n[saqlume: 4 bytes of output left out]\nbbbb');

    await log.close();
    expect(text(), 'head\n[saqlume: 6 bytes of output left out]\nbbcc');
  });

  test('the file never grows past head, tail and the line', () async {
    final log = await RunLog.open(path, head: 1000, tail: 1000);
    final chunk = List<int>.filled(777, 0x41);

    for (var i = 0; i < 400; i++) {
      log.add(chunk);
    }
    await log.close();

    final size = File(path).lengthSync();
    expect(size, lessThan(2000 + 64));
    expect(text(), contains('[saqlume: ${777 * 400 - 2000} bytes'));
  });

  test('output after the close is not written', () async {
    final log = await RunLog.open(path, head: 4, tail: 4);

    log.add(utf8.encode('in'));
    await log.close();
    log.add(utf8.encode('late'));
    await log.close();

    expect(text(), 'in');
  });
}
