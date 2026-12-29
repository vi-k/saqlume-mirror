/// What the block remembers from one look to the next, for as long as the
/// window lives.
class LoadMemory {
  /// How long a session takes next to nothing before it leaves for the quiet.
  static const patience = Duration(seconds: 30);

  /// The keys of the rows that stand unfolded.
  final Set<String> _open = {};

  /// Since when each session has been quiet; null for one that is not.
  Map<String, DateTime?> _quietSince = const {};
  DateTime? _lookedAt;

  bool isOpen(String key) => _open.contains(key);

  void turn(String key) {
    if (!_open.remove(key)) _open.add(key);
  }

  /// Which of [quiet] — every session, and whether it takes next to nothing
  /// now — stand with the quiet. One seen for the first time, or not looked at
  /// for [patience], is taken as it is.
  Set<String> settled(Map<String, bool> quiet, DateTime now) {
    final before = _lookedAt;
    final fresh = before != null && now.difference(before) < patience;
    final known = fresh ? _quietSince : const <String, DateTime?>{};
    _quietSince = {
      for (final MapEntry(key: id, value: isQuiet) in quiet.entries)
        id: !isQuiet
            ? null
            : known.containsKey(id)
            ? known[id] ?? now
            : now.subtract(patience),
    };
    _lookedAt = now;
    return {
      for (final MapEntry(key: id, value: since) in _quietSince.entries)
        if (since != null && now.difference(since) >= patience) id,
    };
  }
}
