import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'sim/start_conditions.dart';
import 'sim/world.dart';
import 'sim/world_land.dart';
import 'world_store.dart';

/// Keeps the world's clock: steps the world in real time, tells listeners when
/// a shown world changed, and loads and saves it through a [WorldStore].
///
/// The world goes on whenever the app runs, shown or not. A shown page is
/// stepped every [shownBeat] while the world is being created and every
/// [lifeBeat] once it lives, so its animals walk smoothly; a hidden one
/// every [hiddenBeat], in a bigger batch, notifying only if [summaryShown].
///
/// Listeners hear of a shown world when its [World.revision] changes: its
/// land, its year, its chronicle. A shown living world also ticks [frames]
/// on every beat, for the animals that walk between revisions.
///
/// For the debug controls of the page the world's time can run faster or
/// stand ([speed]), and the sketch's test tools can be used on it ([act]).
/// Neither is written with the world: a new launch runs at 1.
final class WorldRunner extends ChangeNotifier {
  WorldRunner({
    required WorldStore store,
    this.shownBeat = const Duration(milliseconds: 100),
    this.lifeBeat = const Duration(milliseconds: 33),
    this.hiddenBeat = const Duration(seconds: 1),
    this.saveEvery = const Duration(minutes: 2),
    this.longestCatchUp = const Duration(seconds: 2),
    this.stepBudget = const Duration(milliseconds: 20),
    int Function()? newSeed,
    @visibleForTesting void Function(World world)? stepWorld,
    @visibleForTesting GrowWorld? growWorld,
    // A private field cannot be a named initializing formal on this SDK.
    // ignore: prefer_initializing_formals
  }) : _store = store,
       _newSeed = newSeed ?? _secureSeed,
       _stepWorld = stepWorld ?? _stepOnce,
       _growWorld = growWorld ?? growApart;

  static void _stepOnce(World world) => world.step();

  /// Grows a new world as [World.create] does, on an isolate of its own:
  /// the start forest of a wooded preset takes a tenth of a second and
  /// more, which the page's frames cannot spare.
  static Future<World> growApart(
    StartConditions c,
    int seed, {
    required double aspect,
    required int size,
  }) => Isolate.run(() => World.create(c, seed, aspect: aspect, size: size));

  static int _secureSeed() => Random.secure().nextInt(1 << 32);

  static const _microsPerSecond = 1000000;

  final WorldStore _store;
  final int Function() _newSeed;

  /// Lets one tick of the world pass: [World.step], unless a case steps
  /// it otherwise.
  final void Function(World world) _stepWorld;

  /// Grows a new world: [growApart], unless a case grows it otherwise.
  final GrowWorld _growWorld;

  /// How often a shown page is stepped while its world is being created.
  final Duration shownBeat;

  /// How often a shown page is stepped once its world lives: 30 frames a
  /// second.
  final Duration lifeBeat;

  /// How often a hidden page is stepped.
  final Duration hiddenBeat;

  /// How often the running world is written to the store: every 2 minutes,
  /// about 100 MB of gzip a day. The app's quit writes it too, so a crash
  /// alone loses up to that much of the world.
  final Duration saveEvery;

  /// The most real time one beat turns into world time. A longer gap (the Mac
  /// slept) is not the world's time.
  final Duration longestCatchUp;

  /// The most time one beat spends stepping the world faster than real time
  /// ([speed] above 1): what the beat owes beyond its real time is dropped
  /// once this is spent, so a shown page still draws its frames.
  final Duration stepBudget;

  /// The speeds the debug controls offer: standing, real time, ten and a
  /// hundred times faster.
  static const speeds = [0, 1, 10, 100];

  int _speed = 1;

  /// Ticks counted toward [pace] and the real microseconds they took.
  int _paceTicks = 0;
  int _paceMicros = 0;
  final _pace = ValueNotifier<double>(1);

  World? _world;

  /// Counts [create] and [discard]: a [load] that sees it change while it
  /// waits leaves the world to the owner's choice.
  int _choices = 0;
  int _creations = 0;

  /// A visible data panel requests updates even off the World page, at the
  /// slower hidden beat; it does not make the map run at its visible rate.
  bool summaryShown = false;
  String? _unreadableMovedTo;
  bool _failed = false;
  bool _shown = false;
  bool _closed = false;
  Future<void>? _closing;
  bool _savePending = false;

  Timer? _beatTimer;
  Timer? _saveTimer;
  DateTime? _lastBeat;

  /// Real microseconds times ticks per second not yet turned into a whole
  /// tick: below one tick, of the world's clock ([speed] times real time)
  /// while the beats keep up with it, and of real time after a beat cut
  /// short by its [stepBudget], so that real time's ticks add up while the
  /// beats are cut. On the beat that goes from one to the other the
  /// fraction passes over as it is: off by less than a tick, once, never
  /// adding up.
  int _carry = 0;
  int _notifiedRevision = -1;

  /// The length of the beat running now.
  Duration? _beatLength;

  /// The tail of the write queue; `null` while nothing was ever queued.
  Future<void>? _queueTail;

  final _frames = _Frames();
  final _summaries = _Frames();

  /// Ticks on every beat that leaves a shown world living: its animals have
  /// moved, though its [World.revision] may be the same. Hidden, or while
  /// the world is created, it stays still.
  Listenable get frames => _frames;

  /// Data-only updates while the map is hidden; never repaint the map.
  Listenable get summaries => _summaries;

  /// The world, or `null` when there is none (not loaded, unreadable or
  /// discarded).
  World? get world => _world;

  /// Successful explicit creations in this runner, excluding saved-world loads.
  int get creations => _creations;

  /// Where an unreadable saved world was put away, or `null`. Cleared by
  /// [create].
  String? get unreadableMovedTo => _unreadableMovedTo;

  /// Whether a step of the world threw: its clock stopped, and it is no
  /// longer written, so the last save before the failure stays whole.
  /// Cleared by [create], [load] and [discard].
  bool get failed => _failed;

  /// Whether the page is on screen. A shown world is stepped more often and
  /// tells listeners about changes.
  bool get shown => _shown;

  set shown(bool value) {
    if (_shown == value) return;
    _shown = value;
    if (_beatTimer != null) _startBeat();
  }

  /// How many times faster than real time the world goes, one of [speeds]:
  /// 0 stands it still, though the page still draws and the world is still
  /// saved. Not written with the world; a new runner starts at 1. Set
  /// after [close], it stays as it was.
  int get speed => _speed;

  set speed(int value) {
    if (!speeds.contains(value)) {
      throw ArgumentError.value(value, 'speed', 'not one of $speeds');
    }
    if (_closed || _speed == value) return;
    _speed = value;
    _resetPace();
    notifyListeners();
  }

  /// Starts [pace] over at [speed]: the ticks counted so far were of
  /// another speed or another world.
  void _resetPace() {
    _paceTicks = 0;
    _paceMicros = 0;
    _pace.value = _speed.toDouble();
  }

  /// How many times faster than real time the world went over about the
  /// last second: [speed] while the beats keep up with it, less where a
  /// beat ran out of its [stepBudget]. Never below 1 while running: a beat
  /// always does the ticks of real time.
  ValueListenable<double> get pace => _pace;

  /// Uses one of the sketch's test tools on the world, if there is one,
  /// and shows what it did at once, even while the world stands: a debug
  /// control of the page. [tool] is one of [World.lightFire],
  /// [World.plague], [World.takeField], [World.fenceWater] and
  /// [World.leave].
  void act(void Function(World world) tool) {
    final world = _world;
    if (world == null || _closed || _failed) return;
    tool(world);
    // Always, not only on a new revision: what people hold may have
    // changed, and the controls show it.
    _notifiedRevision = world.revision;
    notifyListeners();
    // The animals the plague took are gone from the next frame on.
    if (identical(_world, world)) _frames.tell();
  }

  /// Reads the saved world. When there is one, its clock runs. A saved world
  /// that cannot be read is put away and [unreadableMovedTo] says where.
  ///
  /// A saved world whose nature alone cannot be read goes on with its
  /// nature grown anew ([World.natureRegrown]); the file as it was is
  /// first copied away under the same dated name, so nothing is lost when
  /// the world is next written, and the copy is logged.
  ///
  /// A world created or discarded while the file is read stays as the
  /// owner made it: what the file held is no longer his world. A read or a
  /// setting aside that fails leaves no world and is logged; it never
  /// throws.
  Future<void> load() => _load().onError((error, stack) {
    debugPrint('World: the saved world could not be read: $error\n$stack');
  });

  Future<void> _load() async {
    final choices = _choices;
    final json = await _store.read();
    if (_closed || _choices != choices) return;
    if (json != null) {
      World? loaded;
      try {
        loaded = World.fromJson(jsonDecode(json) as Map<String, Object?>);
        // The one deliberate catch-all: fromJson can fail with any error type
        // (TypeError, RangeError, StateError, FormatException, ...), and every
        // one of them means the same: this file is not a world.
        // ignore: avoid_catches_without_on_clauses
      } catch (_) {
        loaded = null;
      }
      _failed = false;
      if (loaded == null) {
        _stopClock();
        _world = null;
        // In the queue, ahead of any write of a world created meanwhile,
        // which it would otherwise take away with it.
        final aside = await _queued(_store.setAside);
        if (_choices != choices) return;
        _unreadableMovedTo = aside;
        notifyListeners();
        return;
      }
      if (loaded.natureRegrown) {
        final copy = await _queued(_store.copyAside);
        debugPrint(
          'World: its nature could not be read and grows anew; '
          'the saved world was copied to $copy',
        );
        if (_closed || _choices != choices) return;
      }
      _world = loaded;
      _unreadableMovedTo = null;
      _startClock();
    }
    notifyListeners();
  }

  /// Creates a new world from [c] whose shown land has the shape [aspect],
  /// width over height, on a map [size] cells across, writes it at once and
  /// starts its clock. The world grows away from the page ([growApart]);
  /// a create or a [discard] that comes while it grows, or a [close],
  /// wins, and this world is dropped.
  Future<void> create(
    StartConditions c, {
    double aspect = WorldLand.defaultAspect,
    int size = WorldLand.newSize,
  }) async {
    if (_closed) return;
    final choice = ++_choices;
    final world = await _growWorld(c, _newSeed(), aspect: aspect, size: size);
    if (_closed || _choices != choice) return;
    _world = world;
    _creations++;
    _unreadableMovedTo = null;
    _failed = false;
    // A new world does not stand still: a pause is lifted, a speed kept.
    if (_speed == 0) _speed = 1;
    _resetPace();
    _startClock();
    notifyListeners();
    await _enqueue(_writeWorld);
  }

  /// Stops the clock, deletes the saved world and forgets the world.
  Future<void> discard() async {
    _choices++;
    _stopClock();
    _world = null;
    _failed = false;
    notifyListeners();
    await _enqueue(_store.clear);
  }

  /// Writes the world as it is, behind any write already queued, and lets
  /// its clock go on: the app may yet stay, when a logout is cancelled.
  Future<void> save() => _enqueue(_writeWorld);

  /// Stops the clock and writes the world one last time. Safe to call twice.
  Future<void> close() => _closing ??= _close();

  /// Stops the clock for good and writes nothing more, at [close] neither:
  /// the folder the world is kept in is about to go to the Trash. Answers
  /// once a write already under way is done.
  Future<void> forget() {
    _closed = true;
    _stopClock();
    _closing ??= Future<void>.value();
    return _enqueue(() async {});
  }

  Future<void> _close() async {
    _closed = true;
    _stopClock();
    await _enqueue(_writeWorld);
  }

  @override
  void dispose() {
    // A failed last write has nobody to tell here; close() itself reports it.
    unawaited(close().onError((_, _) {}));
    _frames.dispose();
    _summaries.dispose();
    _pace.dispose();
    super.dispose();
  }

  void _startClock() {
    _carry = 0;
    _lastBeat = clock.now();
    _notifiedRevision = _world?.revision ?? -1;
    _startBeat();
    _saveTimer?.cancel();
    _saveTimer = Timer.periodic(saveEvery, (_) {
      // A failed periodic save is not worth stopping the world for; the next
      // one tries again.
      // One periodic save waiting behind a slow write is enough.
      if (_savePending) return;
      _savePending = true;
      unawaited(
        _enqueue(() {
          _savePending = false;
          return _writeWorld();
        }).onError((_, _) {}),
      );
    });
  }

  /// The beat the world should be stepped at now.
  Duration get _beatWanted {
    if (!_shown) return hiddenBeat;
    return _world?.phase == WorldPhase.life ? lifeBeat : shownBeat;
  }

  void _startBeat() {
    _beatTimer?.cancel();
    final length = _beatLength = _beatWanted;
    _beatTimer = Timer.periodic(length, (_) => _beat());
  }

  void _stopClock() {
    _beatTimer?.cancel();
    _beatTimer = null;
    _saveTimer?.cancel();
    _saveTimer = null;
    _lastBeat = null;
    _beatLength = null;
  }

  void _beat() {
    final world = _world;
    final last = _lastBeat;
    if (world == null || last == null) return;
    final now = clock.now();
    _lastBeat = now;
    var elapsed = now.difference(last);
    if (elapsed > longestCatchUp) elapsed = longestCatchUp;
    if (elapsed.isNegative) elapsed = Duration.zero;
    final micros = elapsed.inMicroseconds;
    final carried = _carry;
    final owed = carried + micros * World.ticksPerSecond * _speed;
    var ticks = owed ~/ _microsPerSecond;
    _carry = owed % _microsPerSecond;
    try {
      if (_speed > 1) {
        // Faster than real time: the ticks of real time always, the rest
        // while the budget lasts. What does not fit is dropped.
        final real = carried + micros * World.ticksPerSecond;
        final least = real ~/ _microsPerSecond;
        final watch = clock.stopwatch()..start();
        var done = 0;
        while (done < ticks) {
          _stepWorld(world);
          done++;
          if (done >= least && watch.elapsed >= stepBudget) break;
        }
        // Cut short, only real time's part of a tick is carried.
        if (done < ticks) _carry = real % _microsPerSecond;
        ticks = done;
      } else {
        for (var i = 0; i < ticks; i++) {
          _stepWorld(world);
        }
      }
      // Any error at all: a step that threw left the world half stepped,
      // and none of it may reach the save.
      // ignore: avoid_catches_without_on_clauses
    } catch (error, stack) {
      _fail(error, stack);
      return;
    }
    _countPace(ticks, micros);
    if (!_shown) {
      if (summaryShown && ticks > 0) _summaries.tell();
      return;
    }
    if (world.revision != _notifiedRevision) {
      _notifiedRevision = world.revision;
      notifyListeners();
    }
    // A listener may have discarded the world or closed the runner.
    if (!identical(_world, world) || _beatTimer == null) return;
    if (ticks > 0 && world.phase == WorldPhase.life) _frames.tell();
    // The world came to life on this beat: from now on, the life beat.
    if (_beatWanted != _beatLength) _startBeat();
  }

  /// Stops the world after a step of it threw [error]: its clock and its
  /// saves stop, and the file keeps the last world saved before.
  void _fail(Object error, StackTrace stack) {
    _failed = true;
    _stopClock();
    debugPrint('World: a step failed, the world stopped: $error\n$stack');
    notifyListeners();
  }

  /// Counts [ticks] done in [micros] real microseconds toward [pace], which
  /// changes about once a second.
  void _countPace(int ticks, int micros) {
    _paceTicks += ticks;
    _paceMicros += micros;
    if (_paceMicros < _microsPerSecond) return;
    _pace.value =
        _paceTicks * _microsPerSecond / (_paceMicros * World.ticksPerSecond);
    _paceTicks = 0;
    _paceMicros = 0;
  }

  /// Writes the world as it is when its turn in the queue comes. Does nothing
  /// when the world was discarded meanwhile, so no late write brings it back,
  /// nor after a step of it failed ([failed]).
  Future<void> _writeWorld() async {
    final world = _world;
    if (world == null || _failed) return;
    await _store.write(world.toJson());
  }

  /// Runs [op] in the queue, as [_enqueue], and gives back what it gave.
  Future<T> _queued<T>(Future<T> Function() op) async {
    late T result;
    await _enqueue(() async => result = await op());
    return result;
  }

  /// Runs [op] after every earlier store operation ended, so two never
  /// overlap. A failure of [op] goes to its caller only; the queue goes on.
  Future<void> _enqueue(Future<void> Function() op) {
    final previous = _queueTail;
    final done = Completer<void>();
    _queueTail = done.future;
    return () async {
      if (previous != null) await previous;
      try {
        await op();
      } finally {
        done.complete();
      }
    }();
  }
}

/// Grows a new world from [c] and [seed], as [World.create] does.
typedef GrowWorld = Future<World> Function(
  StartConditions c,
  int seed, {
  required double aspect,
  required int size,
});

/// The [WorldRunner.frames] of a runner.
final class _Frames extends ChangeNotifier {
  void tell() => notifyListeners();
}
