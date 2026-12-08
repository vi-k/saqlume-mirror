/// One observed pair, ranked identically to the helper and SQLite.
/// Folding the two facts separately could invent a closed, awake laptop.
enum LidDisplayState {
  openScreenOff,
  openScreenOn,
  closedScreenOff,
  closedScreenOn;

  bool get lidClosed => index >= 2;
  bool get screenOn => index.isOdd;
  bool get isAbnormal => this == closedScreenOn;

  static LidDisplayState? fromWire(Object? value) =>
      value is int && value >= 0 && value < values.length
      ? values[value]
      : null;

  static LidDisplayState? fold(Iterable<LidDisplayState?> states) {
    LidDisplayState? result;
    for (final state in states) {
      if (state != null && (result == null || state.index > result.index)) {
        result = state;
      }
    }
    return result;
  }
}
