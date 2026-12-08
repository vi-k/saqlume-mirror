import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';

void main() {
  test('latest gives the newest, oldest first', () {
    final c = Chronicle();
    for (final e in const [
      ChronicleEvent.emptyWater,
      ChronicleEvent.landRose,
      ChronicleEvent.waterCame,
      ChronicleEvent.landGreened,
    ]) {
      c.add(ChronicleEntry(tick: e.index, event: e, args: const {}));
    }
    expect(c.latest(3).map((e) => e.event), [
      ChronicleEvent.landRose,
      ChronicleEvent.waterCame,
      ChronicleEvent.landGreened,
    ]);
  });
  test('latest of none is empty, and of fewer than asked all of them', () {
    final c = Chronicle();
    expect(c.latest(0), isEmpty);
    expect(c.latest(5), isEmpty);
    c.add(
      const ChronicleEntry(tick: 1, event: ChronicleEvent.landRose, args: {}),
    );
    expect(c.latest(0), isEmpty);
    expect(c.latest(5).single.event, ChronicleEvent.landRose);
    expect(() => c.latest(-1), throwsA(isA<RangeError>()));
  });
  test('the chronicle survives JSON', () {
    final c = Chronicle()
      ..add(
        const ChronicleEntry(
          tick: 5,
          event: ChronicleEvent.waterCame,
          args: {'n': '3'},
        ),
      );
    final back = Chronicle.fromJson(
      jsonDecode(jsonEncode(c.toJson())) as Map<String, Object?>,
    );
    expect(back.entries.single.args, {'n': '3'});
    expect(back.entries.single.event, ChronicleEvent.waterCame);
    expect(() => back.entries.single.args['n'] = '4', throwsUnsupportedError);
  });
}
