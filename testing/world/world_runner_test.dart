import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/world_runner.dart';
import 'package:saqlume/world/world_store.dart';

import '../../test/support/grow_here.dart';

/// A store whose writes take a while and which notes if two overlap.
final class _SlowStore implements WorldStore {
  _SlowStore(this.delay);

  final Duration delay;
  String? json;
  var running = 0;
  var overlapped = false;
  var writes = 0;

  @override
  Future<String?> read() async => json;

  @override
  Future<void> write(Map<String, Object?> world) async {
    final value = jsonEncode(world);
    if (++running > 1) overlapped = true;
    await Future<void>.delayed(delay);
    json = value;
    writes++;
    running--;
  }

  @override
  Future<void> clear() async => json = null;

  @override
  Future<String?> setAside() async => 'aside';

  @override
  Future<String?> copyAside() async => 'aside';
}

/// A store in memory whose read waits for [open], or throws [failure].
final class _GatedStore implements WorldStore {
  _GatedStore(String? json) : _inner = MemoryWorldStore(json);

  final MemoryWorldStore _inner;
  final _gate = Completer<void>();
  Object? failure;

  void open() => _gate.complete();

  /// What the store holds now.
  Future<String?> get held => _inner.read();

  /// What the store held when the read began, as a file read at once.
  @override
  Future<String?> read() async {
    final json = await _inner.read();
    await _gate.future;
    if (failure case final failure?) throw failure;
    return json;
  }

  @override
  Future<void> write(Map<String, Object?> world) => _inner.write(world);

  @override
  Future<void> clear() => _inner.clear();

  @override
  Future<String?> setAside() => _inner.setAside();

  @override
  Future<String?> copyAside() => _inner.copyAside();
}

/// The broadleaf forest, the middle of the presets.
final _forest = StartConditions.of(Preset.broadleaf);

/// A broadleaf world from seed 1 on the first tick of its life, as JSON.
String _living() {
  final world = World.create(_forest, 1);
  while (world.phase != WorldPhase.life) {
    world.step();
  }
  return jsonEncode(world.toJson());
}

void main() {
  test('a shown world moves 120 ticks a second', () {
    fakeAsync((async) {
      final r = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore(),
        newSeed: () => 1,
      )..shown = true;
      r.create(_forest);
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 3));
      expect(r.world!.tick, 360);
      r.dispose();
    });
  });

  test('data panel gets hidden-beat updates without speeding up the map', () {
    fakeAsync((async) {
      final r = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore(),
        newSeed: () => 1,
      );
      r.create(_forest);
      async.flushMicrotasks();
      var told = 0;
      var frames = 0;
      var mapChanges = 0;
      r.summaries.addListener(() => told++);
      r.frames.addListener(() => frames++);
      r.addListener(() => mapChanges++);
      r.summaryShown = true;
      async.elapse(const Duration(milliseconds: 1500));
      expect(r.shown, isFalse);
      expect(r.world!.tick, 120);
      expect(told, 1);
      expect(frames, 0);
      expect(mapChanges, 0);
      r.summaryShown = false;
      async.elapse(const Duration(seconds: 2));
      expect(told, 1);
      r.dispose();
    });
  });

  test('hidden page wakes once a second and tells nobody', () {
    fakeAsync((async) {
      final r = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore(),
        newSeed: () => 1,
      );
      var told = 0;
      r.addListener(() => told++);
      r.create(_forest);
      async.flushMicrotasks();
      final afterCreate = told;
      async.elapse(const Duration(seconds: 10));
      expect(told, afterCreate);
      expect(r.world!.tick, 1200);
      // A beat each second: 1.5 s in, only the first one has happened.
      final other = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore(),
        newSeed: () => 1,
      );
      other.create(_forest);
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 1500));
      expect(other.world!.tick, 120);
      other.dispose();
      r.dispose();
    });
  });

  test('a shown world tells listeners while it changes', () {
    fakeAsync((async) {
      final r = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore(),
        newSeed: () => 1,
      )..shown = true;
      var told = 0;
      r.addListener(() => told++);
      r.create(_forest);
      async.flushMicrotasks();
      final afterCreate = told;
      async.elapse(const Duration(seconds: 1));
      expect(told, greaterThan(afterCreate));
      r.dispose();
    });
  });

  test('a shown world tells listeners when the year turns', () {
    fakeAsync((async) {
      final world = World.create(_forest, 1);
      while (world.phase != WorldPhase.life) {
        world.step();
      }
      final shownRunner = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore(jsonEncode(world.toJson())),
      )..shown = true;
      final hiddenRunner = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore(jsonEncode(world.toJson())),
      );
      shownRunner.load();
      hiddenRunner.load();
      async.flushMicrotasks();
      var shownTold = 0;
      var hiddenTold = 0;
      shownRunner.addListener(() => shownTold++);
      hiddenRunner.addListener(() => hiddenTold++);
      expect(shownRunner.world!.year, 1);
      // A year is 2000 ticks, about 16.7 s.
      async.elapse(const Duration(seconds: 20));
      expect(shownRunner.world!.year, 2);
      expect(shownTold, 1);
      expect(hiddenRunner.world!.year, 2);
      expect(hiddenTold, 0);
      shownRunner.dispose();
      hiddenRunner.dispose();
    });
  });

  test('a shown living world steps every 33 ms', () {
    fakeAsync((async) {
      final r = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore(_living()),
      )..shown = true;
      r.load();
      async.flushMicrotasks();
      var frames = 0;
      var told = 0;
      r.frames.addListener(() => frames++);
      r.addListener(() => told++);
      final start = r.world!.tick;
      async.elapse(const Duration(milliseconds: 32));
      expect(r.world!.tick, start);
      async.elapse(const Duration(milliseconds: 1));
      // 33 ms is 3.96 ticks: three now, the rest carried.
      expect(r.world!.tick, start + 3);
      expect(frames, 1);
      async.elapse(const Duration(milliseconds: 967));
      expect(frames, 30);
      expect(r.world!.tick, closeTo(start + 120, 4));
      // The animals move on every beat; the page hears only of a new
      // revision, and in a calm second there is none.
      expect(told, 0);
      r.dispose();
    });
  });

  test('a hidden one still every second', () {
    fakeAsync((async) {
      final r = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore(_living()),
      );
      r.load();
      async.flushMicrotasks();
      var frames = 0;
      r.frames.addListener(() => frames++);
      final start = r.world!.tick;
      async.elapse(const Duration(milliseconds: 999));
      expect(r.world!.tick, start);
      async.elapse(const Duration(milliseconds: 1));
      expect(r.world!.tick, start + 120);
      async.elapse(const Duration(seconds: 5));
      expect(r.world!.tick, start + 720);
      expect(frames, 0);
      // Shown, it takes the life beat; hidden again, the second.
      r.shown = true;
      async.elapse(const Duration(milliseconds: 33));
      expect(frames, 1);
      r.shown = false;
      final hidden = r.world!.tick;
      async.elapse(const Duration(milliseconds: 999));
      expect(r.world!.tick, hidden);
      expect(frames, 1);
      r.dispose();
    });
  });

  test('creation keeps its beat', () {
    fakeAsync((async) {
      final r = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore(),
        newSeed: () => 1,
      )..shown = true;
      var frames = 0;
      r.frames.addListener(() => frames++);
      r.create(_forest);
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 99));
      expect(r.world!.tick, 0);
      async.elapse(const Duration(milliseconds: 1));
      expect(r.world!.tick, 12);
      expect(frames, 0);
      r.dispose();

      // A world twelve ticks short of life goes at the creation beat until
      // its life begins, then at the life beat.
      final world = World.create(_forest, 1);
      while (world.phase != WorldPhase.life) {
        world.step();
      }
      final life = world.tick;
      final early = World.create(_forest, 1);
      while (early.tick < life - 12) {
        early.step();
      }
      final coming = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore(jsonEncode(early.toJson())),
      )..shown = true;
      var comingFrames = 0;
      coming.frames.addListener(() => comingFrames++);
      coming.load();
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 99));
      expect(coming.world!.tick, life - 12);
      async.elapse(const Duration(milliseconds: 1));
      expect(coming.world!.tick, life);
      expect(coming.world!.phase, WorldPhase.life);
      final framesThen = comingFrames;
      async.elapse(const Duration(milliseconds: 33));
      expect(coming.world!.tick, life + 3);
      expect(comingFrames, framesThen + 1);
      coming.dispose();
    });
  });

  test('a beat that is not a whole tick keeps the fraction', () {
    fakeAsync((async) {
      // 7 ms is 0.84 tick: ticks still add up to 120 a second.
      final r = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore(),
        newSeed: () => 1,
        shownBeat: const Duration(milliseconds: 7),
      )..shown = true;
      r.create(_forest);
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 1));
      expect(r.world!.tick, closeTo(120, 1));
      r.dispose();
    });
  });

  test('a long sleep is not world time', () {
    fakeAsync((async) {
      final r = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore(),
        newSeed: () => 1,
      )..shown = true;
      r.create(_forest);
      async.flushMicrotasks();
      final before = r.world!.tick;
      async.elapseBlocking(const Duration(hours: 1));
      async.elapse(const Duration(milliseconds: 100));
      expect(r.world!.tick - before, lessThanOrEqualTo(2 * 120 + 12));
      expect(r.world!.tick - before, greaterThan(0));
      r.dispose();
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('the world is written every two minutes', () {
    fakeAsync((async) {
      final store = MemoryWorldStore();
      final r = WorldRunner(
        growWorld: growHere,
        store: store,
        newSeed: () => 1,
      );
      r.create(_forest);
      async.flushMicrotasks();
      int savedTick() {
        String? saved;
        store.read().then((v) => saved = v);
        async.flushMicrotasks();
        return World.fromJson(jsonDecode(saved!) as Map<String, Object?>).tick;
      }

      // Written once as it was made, and not again for two minutes.
      async.elapse(const Duration(seconds: 119));
      expect(savedTick(), 0);
      async.elapse(const Duration(seconds: 2));
      expect(savedTick(), greaterThan(0));
      r.dispose();
    });
  });

  test('save writes the world as it is, and its clock goes on', () {
    fakeAsync((async) {
      final store = MemoryWorldStore();
      final r = WorldRunner(
        growWorld: growHere,
        store: store,
        newSeed: () => 1,
      );
      r.create(_forest);
      async.elapse(const Duration(seconds: 5));
      final tick = r.world!.tick;
      r.save();
      async.flushMicrotasks();
      String? saved;
      store.read().then((v) => saved = v);
      async.flushMicrotasks();
      expect(
        World.fromJson(jsonDecode(saved!) as Map<String, Object?>).tick,
        tick,
      );
      async.elapse(const Duration(seconds: 1));
      expect(r.world!.tick, greaterThan(tick));
      r.dispose();
    });
  });

  /// The app's data goes to the Trash (the owner's word of 2026-11-01): a
  /// write already under way ends first, and nothing is written after,
  /// neither by the clock nor at close.
  test('a forgotten world writes nothing more', () {
    fakeAsync((async) {
      final store = _SlowStore(const Duration(milliseconds: 300));
      final r = WorldRunner(
        growWorld: growHere,
        store: store,
        newSeed: () => 1,
      );
      r.create(_forest);
      async.flushMicrotasks();
      r.save();
      async.flushMicrotasks();
      final under = store.writes;

      var forgotten = false;
      r.forget().then((_) => forgotten = true);
      async.flushMicrotasks();
      expect(forgotten, isFalse, reason: 'a write is under way');
      async.elapse(const Duration(seconds: 1));
      expect(forgotten, isTrue);
      final after = store.writes;
      expect(after, greaterThan(under));

      final tick = r.world!.tick;
      async.elapse(r.saveEvery * 3);
      expect(r.world!.tick, tick, reason: 'the clock stopped');
      r.close();
      r.dispose();
      async.elapse(const Duration(seconds: 1));
      expect(store.writes, after);
    });
  });

  test('a world read at launch goes on', () {
    fakeAsync((async) {
      final first = World.create(_forest, 1);
      while (first.tick < 500) {
        first.step();
      }
      final store = MemoryWorldStore(jsonEncode(first.toJson()));
      final r = WorldRunner(growWorld: growHere, store: store);
      r.load();
      async.flushMicrotasks();
      expect(r.world!.tick, 500);
      async.elapse(const Duration(seconds: 1));
      expect(r.world!.tick, 620);
      r.dispose();
    });
  });

  for (final bad in ['{oops', '{}']) {
    test('an unreadable world ($bad) says where it went and runs nothing', () {
      fakeAsync((async) {
        final store = MemoryWorldStore(bad);
        final r = WorldRunner(growWorld: growHere, store: store);
        var told = 0;
        r.addListener(() => told++);
        r.load();
        async.flushMicrotasks();
        expect(r.world, isNull);
        expect(r.unreadableMovedTo, 'memory-unreadable');
        expect(told, 1);
        async.elapse(const Duration(seconds: 5));
        expect(r.world, isNull);
        String? left = 'unset';
        store.read().then((v) => left = v);
        async.flushMicrotasks();
        expect(left, isNull);
        r.dispose();
      });
    });
  }

  test('a world whose nature cannot be read goes on, copied aside first', () {
    fakeAsync((async) {
      final json = jsonDecode(_living()) as Map<String, Object?>;
      (json['nature']! as Map<String, Object?>).remove('arrived');
      final saved = jsonEncode(json);
      final store = MemoryWorldStore(saved);
      final r = WorldRunner(growWorld: growHere, store: store);
      r.load();
      async.flushMicrotasks();
      expect(r.world, isNotNull);
      expect(r.world!.natureRegrown, isTrue);
      expect(r.world!.tick, json['tick']);
      expect(r.unreadableMovedTo, isNull);
      expect(store.copied, saved);
      async.elapse(const Duration(seconds: 1));
      expect(r.world!.tick, (json['tick']! as int) + 120);
      r.dispose();
    });
  });

  test('a world read whole is not copied aside', () {
    fakeAsync((async) {
      final store = MemoryWorldStore(_living());
      final r = WorldRunner(growWorld: growHere, store: store);
      r.load();
      async.flushMicrotasks();
      expect(r.world, isNotNull);
      expect(r.world!.natureRegrown, isFalse);
      expect(store.copied, isNull);
      r.dispose();
    });
  });

  test('a step that throws stops the world and keeps the last save', () {
    fakeAsync((async) {
      final store = MemoryWorldStore(_living());
      final start = World.fromJson(
        jsonDecode(_living()) as Map<String, Object?>,
      ).tick;
      // Breaks 40 s in: after the save at 30 s, before the one at 60 s.
      final breaksAt = start + 40 * World.ticksPerSecond;
      final r = WorldRunner(
        growWorld: growHere,
        store: store,
        saveEvery: const Duration(seconds: 30),
        stepWorld: (w) {
          if (w.tick >= breaksAt) throw StateError('a broken step');
          w.step();
        },
      )..shown = true;
      var told = 0;
      r.addListener(() => told++);
      r.load();
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 35));
      String? saved;
      store.read().then((v) => saved = v);
      async.flushMicrotasks();
      expect(r.failed, isFalse);
      final good = saved;
      expect(
        (jsonDecode(good!) as Map<String, Object?>)['tick'],
        greaterThan(start),
      );

      final heard = told;
      async.elapse(const Duration(seconds: 10));
      expect(r.failed, isTrue);
      expect(told, greaterThan(heard));
      expect(r.world!.tick, breaksAt);

      // The clock and the saves stand; nothing writes over the last save.
      async.elapse(const Duration(seconds: 61));
      expect(r.world!.tick, breaksAt);
      r.save();
      async.flushMicrotasks();
      r.act((w) => w.plague());
      store.read().then((v) => saved = v);
      async.flushMicrotasks();
      expect(saved, good);

      // A new world goes on as ever.
      r.create(_forest);
      async.flushMicrotasks();
      expect(r.failed, isFalse);
      async.elapse(const Duration(seconds: 1));
      expect(r.world!.tick, 120);
      r.close();
      async.flushMicrotasks();
      store.read().then((v) => saved = v);
      async.flushMicrotasks();
      expect(saved, isNot(good));
      r.dispose();
    });
  });

  test('a world that failed is not written as the app closes', () {
    fakeAsync((async) {
      final store = MemoryWorldStore(_living());
      final r = WorldRunner(
        growWorld: growHere,
        store: store,
        stepWorld: (_) => throw StateError('a broken step'),
      );
      r.load();
      async.flushMicrotasks();
      final before = r.world!.toJson()['tick'];
      async.elapse(const Duration(seconds: 2));
      expect(r.failed, isTrue);
      r.close();
      async.flushMicrotasks();
      String? saved;
      store.read().then((v) => saved = v);
      async.flushMicrotasks();
      expect(saved, _living());
      expect(r.world!.tick, before);
      r.dispose();
    });
  });

  test('a world from before the presets is set aside', () {
    fakeAsync((async) {
      final json = World.create(_forest, 1, size: 52).toJson()
        ..['conditions'] = {
          'climate': 'temperate',
          'water': 'rivers',
          'trees': 'medium',
          'ores': ['copper', 'tin', 'iron'],
          'stone': true,
          'fire': true,
        };
      final store = MemoryWorldStore(jsonEncode(json));
      final r = WorldRunner(growWorld: growHere, store: store);
      r.load();
      async.flushMicrotasks();
      expect(r.world, isNull);
      expect(r.unreadableMovedTo, 'memory-unreadable');
      String? left = 'unset';
      store.read().then((v) => left = v);
      async.flushMicrotasks();
      expect(left, isNull);
      r.dispose();
    });
  });

  test('a world created while the saved one is read stays', () {
    fakeAsync((async) {
      final store = _GatedStore(_living());
      final r = WorldRunner(
        growWorld: growHere,
        store: store,
        newSeed: () => 7,
      );
      r.load();
      r.create(_forest);
      async.flushMicrotasks();
      store.open();
      async.flushMicrotasks();
      expect(r.world!.seed, 7);
      String? held;
      store.held.then((v) => held = v);
      async.flushMicrotasks();
      expect(jsonDecode(held!)['seed'], 7);
      r.dispose();
    });
  });

  test('a world discarded while the saved one is read stays gone', () {
    fakeAsync((async) {
      final store = _GatedStore(_living());
      final r = WorldRunner(growWorld: growHere, store: store);
      r.load();
      r.discard();
      async.flushMicrotasks();
      store.open();
      async.flushMicrotasks();
      expect(r.world, isNull);
      String? held = 'unset';
      store.held.then((v) => held = v);
      async.flushMicrotasks();
      expect(held, isNull);
      r.dispose();
    });
  });

  test('an unreadable world read while a new one is made is not set aside '
      'over it', () {
    fakeAsync((async) {
      final store = _GatedStore('{oops');
      final r = WorldRunner(
        growWorld: growHere,
        store: store,
        newSeed: () => 7,
      );
      r.load();
      r.create(_forest);
      async.flushMicrotasks();
      store.open();
      async.flushMicrotasks();
      expect(r.world!.seed, 7);
      expect(r.unreadableMovedTo, isNull);
      String? held;
      store.held.then((v) => held = v);
      async.flushMicrotasks();
      expect(jsonDecode(held!)['seed'], 7);
      r.dispose();
    });
  });

  test('a read that fails leaves no world and says so in the log', () {
    final printed = <String?>[];
    final print = debugPrint;
    debugPrint = (message, {wrapWidth}) => printed.add(message);
    addTearDown(() => debugPrint = print);
    fakeAsync((async) {
      final store = _GatedStore(_living())
        ..failure = const FileSystemException('denied', 'world.json.gz');
      final r = WorldRunner(growWorld: growHere, store: store);
      Object? error;
      var done = false;
      r.load().then(
        (_) {
          done = true;
        },
        onError: (Object e) {
          error = e;
        },
      );
      store.open();
      async.flushMicrotasks();
      expect(error, isNull);
      expect(done, isTrue);
      expect(r.world, isNull);
      expect(printed.single, contains('denied'));
      r.dispose();
    });
  });

  test('create forgets where an unreadable world went', () {
    fakeAsync((async) {
      final r = WorldRunner(
        growWorld: growHere,
        store: MemoryWorldStore('{oops'),
        newSeed: () => 1,
      );
      r.load();
      async.flushMicrotasks();
      expect(r.unreadableMovedTo, isNotNull);
      r.create(_forest);
      async.flushMicrotasks();
      expect(r.unreadableMovedTo, isNull);
      expect(r.world, isNotNull);
      r.dispose();
    });
  });

  test('a world grown apart is the world World.create grows', () async {
    final apart = await WorldRunner.growApart(
      _forest,
      1,
      aspect: 1.6,
      size: 52,
    );
    expect(
      jsonEncode(apart.toJson()),
      jsonEncode(World.create(_forest, 1, aspect: 1.6, size: 52).toJson()),
    );
  });

  test('a runner told nothing grows its world apart', () async {
    final r = WorldRunner(store: MemoryWorldStore(), newSeed: () => 1);
    await r.create(_forest, size: 52);
    expect(
      jsonEncode(r.world!.toJson()),
      jsonEncode(World.create(_forest, 1, size: 52).toJson()),
    );
    await r.close();
    r.dispose();
  });

  test('a discard or a create while a world grows wins over it', () {
    fakeAsync((async) {
      final growing = <Completer<World>>[];
      Future<World> grow(
        StartConditions c,
        int seed, {
        required double aspect,
        required int size,
      }) {
        final done = Completer<World>();
        growing.add(done);
        return done.future;
      }

      final store = MemoryWorldStore();
      final r = WorldRunner(growWorld: grow, store: store, newSeed: () => 1);
      r.create(_forest);
      async.flushMicrotasks();
      expect(r.world, isNull);
      r.discard();
      growing[0].complete(World.create(_forest, 1, size: 52));
      async.flushMicrotasks();
      expect(r.world, isNull);
      String? left = 'unset';
      store.read().then((v) => left = v);
      async.flushMicrotasks();
      expect(left, isNull);

      r.create(_forest);
      r.create(StartConditions.of(Preset.desert));
      final later = World.create(StartConditions.of(Preset.desert), 1);
      growing[2].complete(later);
      async.flushMicrotasks();
      expect(r.world, same(later));
      growing[1].complete(World.create(_forest, 1, size: 52));
      async.flushMicrotasks();
      expect(r.world, same(later));
      r.dispose();
      async.flushTimers();
    });
  });

  test('discard stops the clock and forgets the world', () {
    fakeAsync((async) {
      final store = MemoryWorldStore();
      final r = WorldRunner(
        growWorld: growHere,
        store: store,
        newSeed: () => 1,
      );
      r.create(_forest);
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 1));
      r.discard();
      async.flushMicrotasks();
      expect(r.world, isNull);
      async.elapse(const Duration(seconds: 61));
      String? left = 'unset';
      store.read().then((v) => left = v);
      async.flushMicrotasks();
      expect(left, isNull);
      r.dispose();
    });
  });

  test('writes never overlap and a discard is not undone by a late one', () {
    fakeAsync((async) {
      final store = _SlowStore(const Duration(seconds: 5));
      final r = WorldRunner(
        growWorld: growHere,
        store: store,
        newSeed: () => 1,
        saveEvery: const Duration(seconds: 2),
      );
      r.create(_forest);
      async.elapse(const Duration(seconds: 20));
      r.discard();
      async.elapse(const Duration(seconds: 60));
      expect(store.overlapped, isFalse);
      expect(store.json, isNull);
      r.dispose();
      async.flushTimers();
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('a slow write does not pile up periodic saves', () {
    fakeAsync((async) {
      final store = _SlowStore(const Duration(seconds: 5));
      final r = WorldRunner(
        growWorld: growHere,
        store: store,
        newSeed: () => 1,
        saveEvery: const Duration(seconds: 2),
      );
      r.create(_forest);
      async.elapse(const Duration(seconds: 20));
      r.close();
      async.elapse(const Duration(seconds: 100));
      // About one write per five seconds, plus one waiting and the last one.
      expect(store.writes, lessThanOrEqualTo(7));
      expect(store.overlapped, isFalse);
      r.dispose();
      async.flushTimers();
    });
  });

  test('close then dispose writes the last time once', () {
    fakeAsync((async) {
      final store = _SlowStore(Duration.zero);
      final r = WorldRunner(
        growWorld: growHere,
        store: store,
        newSeed: () => 1,
      );
      r.create(_forest);
      async.elapse(const Duration(milliseconds: 1));
      expect(store.writes, 1);
      r.close();
      r.dispose();
      async.elapse(const Duration(milliseconds: 1));
      expect(store.writes, 2);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('close waits for the write in flight, then writes last', () {
    fakeAsync((async) {
      final store = _SlowStore(const Duration(seconds: 5));
      final r = WorldRunner(
        growWorld: growHere,
        store: store,
        newSeed: () => 1,
      );
      r.create(_forest);
      async.elapse(const Duration(seconds: 1)); // create's write is in flight
      var closed = false;
      r.close().then((_) => closed = true);
      async.elapse(const Duration(seconds: 20));
      expect(closed, isTrue);
      expect(store.overlapped, isFalse);
      expect(store.writes, 2);
      r.dispose();
      async.flushTimers();
    });
  });

  group('speed', () {
    test('a new runner runs in real time', () {
      final r = WorldRunner(growWorld: growHere, store: MemoryWorldStore());
      expect(r.speed, 1);
      expect(r.pace.value, 1);
      expect(() => r.speed = 5, throwsArgumentError);
      r.dispose();
    });

    for (final (shown, factor) in [
      (true, 10),
      (true, 100),
      (false, 10),
      (false, 100),
    ]) {
      final where = shown ? 'shown' : 'hidden';
      test('×$factor steps $factor times as many ticks, $where', () {
        fakeAsync((async) {
          final r =
              WorldRunner(
                  growWorld: growHere,
                  store: MemoryWorldStore(_living()),
                )
                ..shown = shown
                ..speed = factor;
          r.load();
          async.flushMicrotasks();
          final start = r.world!.tick;
          async.elapse(const Duration(seconds: 3));
          expect(r.world!.tick, closeTo(start + 360 * factor, factor * 4));
          expect(r.pace.value, closeTo(factor, factor * 0.05));
          r.dispose();
        });
      });
    }

    test('paused, the world stands but is drawn and saved', () {
      fakeAsync((async) {
        final store = _SlowStore(Duration.zero)..json = _living();
        final r = WorldRunner(
          growWorld: growHere,
          store: store,
          saveEvery: const Duration(seconds: 30),
        )..shown = true;
        r.load();
        async.flushMicrotasks();
        var told = 0;
        r.addListener(() => told++);
        r.speed = 0;
        expect(told, 1, reason: 'the controls hear of the speed');
        expect(r.pace.value, 0);
        final start = r.world!.tick;
        async.elapse(const Duration(seconds: 31));
        expect(r.world!.tick, start);
        expect(r.pace.value, 0);
        expect(store.writes, 1, reason: 'the periodic save goes on');
        // A tool used while it stands shows at once.
        var frames = 0;
        r.frames.addListener(() => frames++);
        r.act((w) => w.plague());
        expect(frames, 1);
        expect(told, 2);
        r.speed = 1;
        async.elapse(const Duration(seconds: 1));
        expect(r.world!.tick, closeTo(start + 120, 4));
        r.dispose();
        async.flushTimers();
      });
    });

    test('a beat out of its budget does real time and shows the pace', () {
      fakeAsync((async) {
        // A zero budget runs out on the first tick: each beat does only
        // the ticks of real time.
        final r = WorldRunner(
          growWorld: growHere,
          store: MemoryWorldStore(_living()),
          stepBudget: Duration.zero,
        )..shown = true;
        r.load();
        async.flushMicrotasks();
        r.speed = 100;
        expect(r.pace.value, 100);
        final start = r.world!.tick;
        async.elapse(const Duration(seconds: 3));
        expect(r.world!.tick, closeTo(start + 360, 4));
        expect(r.pace.value, closeTo(1, 0.05));
        r.dispose();
      });
    });

    test('a beat steps faster time until its budget is spent', () {
      fakeAsync((async) {
        // Each tick takes a millisecond: a beat of 33 ms at ×100 owes
        // 396 ticks, its 20 ms budget holds 20 of them.
        var steps = 0;
        final r = WorldRunner(
          growWorld: growHere,
          store: MemoryWorldStore(_living()),
          stepWorld: (w) {
            w.step();
            steps++;
            async.elapseBlocking(const Duration(milliseconds: 1));
          },
        )..shown = true;
        r.load();
        async.flushMicrotasks();
        r.speed = 100;
        final start = r.world!.tick;
        var beats = 0;
        r.frames.addListener(() => beats++);
        async.elapse(const Duration(seconds: 3));
        expect(beats, greaterThan(50));
        expect(steps / beats, closeTo(20, 1));
        expect(r.world!.tick, start + steps);
        // About 20 ticks in each 53 ms, a beat and its steps: some five
        // times real time.
        expect(r.pace.value, inExclusiveRange(4, 7));
        r.dispose();
      });
    });

    test('a new world starts its pace over', () {
      fakeAsync((async) {
        final r = WorldRunner(
          growWorld: growHere,
          store: MemoryWorldStore(),
          stepBudget: Duration.zero,
        )..shown = true;
        r.create(_forest);
        async.flushMicrotasks();
        r.speed = 10;
        async.elapse(const Duration(seconds: 2));
        expect(r.pace.value, lessThan(10), reason: 'cut by the budget');
        r.discard();
        async.flushMicrotasks();
        r.create(_forest);
        async.flushMicrotasks();
        expect(r.pace.value, 10);
        r.dispose();
      });
    });

    test('the speed stays as it was after close', () {
      fakeAsync((async) {
        final r = WorldRunner(growWorld: growHere, store: MemoryWorldStore())
          ..speed = 10;
        var told = 0;
        r.addListener(() => told++);
        r.close();
        async.flushMicrotasks();
        r.speed = 100;
        expect(r.speed, 10);
        expect(r.pace.value, 10);
        expect(told, 0);
        r.dispose();
        async.flushMicrotasks();
      });
    });

    test('what people hold is written with the world and read back', () {
      fakeAsync((async) {
        final store = MemoryWorldStore(_living());
        final r = WorldRunner(growWorld: growHere, store: store);
        r.load();
        async.flushMicrotasks();
        var cells = const <int>[];
        r.act((w) => cells = w.takeField());
        expect(cells, isNotEmpty);
        r.save();
        async.flushMicrotasks();
        r.dispose();
        async.flushMicrotasks();
        final again = WorldRunner(growWorld: growHere, store: store);
        again.load();
        async.flushMicrotasks();
        expect(again.world!.holds, [cells]);
        again.dispose();
        async.flushTimers();
      });
    });

    test('a new world lifts a pause and keeps a speed', () {
      fakeAsync((async) {
        final r = WorldRunner(growWorld: growHere, store: MemoryWorldStore())
          ..speed = 0;
        r.create(_forest);
        async.flushMicrotasks();
        expect(r.speed, 1);
        expect(r.pace.value, 1);
        async.elapse(const Duration(seconds: 1));
        expect(r.world!.tick, greaterThan(0));
        r.speed = 10;
        r.discard();
        async.flushMicrotasks();
        r.create(_forest);
        async.flushMicrotasks();
        expect(r.speed, 10);
        r.dispose();
      });
    });

    test('the speed is not written with the world', () {
      fakeAsync((async) {
        final store = MemoryWorldStore(_living());
        final r = WorldRunner(growWorld: growHere, store: store)..speed = 10;
        r.load();
        async.flushMicrotasks();
        r.save();
        async.flushMicrotasks();
        r.dispose();
        async.flushMicrotasks();
        String? json;
        store.read().then((v) => json = v);
        async.flushMicrotasks();
        expect(json, isNot(contains('speed')));
        final again = WorldRunner(growWorld: growHere, store: store);
        again.load();
        async.flushMicrotasks();
        expect(again.world, isNotNull);
        expect(again.speed, 1);
        again.dispose();
        async.flushTimers();
      });
    });

    test('a tool does nothing without a world', () {
      final r = WorldRunner(growWorld: growHere, store: MemoryWorldStore());
      var used = false;
      r.act((_) => used = true);
      expect(used, isFalse);
      r.dispose();
    });
  });
}
