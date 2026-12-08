/// A small seeded random generator (mulberry32).
///
/// The world must grow the same from the same seed and go on the same after
/// being read back from disk, so the generator is written out here instead of
/// using `dart:math`'s `Random`, whose sequence is not promised to stay put and
/// whose state cannot be saved. The whole state is one 32-bit number.
final class WorldRandom {
  /// Starts a sequence from [seed]; only its low 32 bits count.
  WorldRandom(int seed) : _state = seed & _mask;

  /// Picks the sequence up from a [state] taken earlier with [state].
  WorldRandom.fromState(int state) : _state = state & _mask;

  static const int _mask = 0xFFFFFFFF;

  int _state;

  /// The 32-bit state to save; feed it to [WorldRandom.fromState].
  int get state => _state;

  /// The next number in `[0, 1)`.
  double next() => _nextBits() / 4294967296;

  /// The next whole number in `[0, max)`; [max] must be positive.
  int nextInt(int max) {
    if (max <= 0) throw RangeError.range(max, 1, null, 'max');
    return (next() * max).floor();
  }

  int _nextBits() {
    // The dart int is 64-bit signed: every product is masked back to 32 bits,
    // and shifts of unsigned values use >>> so no sign bit drags in.
    _state = (_state + 0x6D2B79F5) & _mask;
    var t = _state;
    t = _imul(t ^ (t >>> 15), t | 1);
    t = (t ^ (t + _imul(t ^ (t >>> 7), t | 61))) & _mask;
    return (t ^ (t >>> 14)) & _mask;
  }

  /// 32-bit multiplication. The plain product of two 32-bit numbers can pass
  /// 64 bits, so one factor is split into 16-bit halves.
  static int _imul(int a, int b) {
    final high = (a >>> 16) & 0xFFFF;
    final low = a & 0xFFFF;
    return (low * b + (((high * b) & 0xFFFF) << 16)) & _mask;
  }
}
