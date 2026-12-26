/// The moments the owner sent something to a session, whichever way: Enter in
/// a console of Claude Code, Return in codex's composer, a prompt of its
/// History, a way under its answer (task 530). The session the owner writes
/// to is theirs again at once: the helper says so only with the session's
/// hook and the next snapshot, and in the seconds between them the owner may
/// have left a session that is about to be removed (`SessionEnder`).
library;

/// The window's own [OwnerSends].
final ownerSends = OwnerSends();

/// Where [ownerSends] says a terminal's Return: codex's terminal knows no
/// row.
String sentKeyOfTerminal(String tty) => 'terminal $tty';

final class OwnerSends {
  final _listeners = <void Function(String key)>[];

  void addListener(void Function(String key) listener) =>
      _listeners.add(listener);

  void removeListener(void Function(String key) listener) =>
      _listeners.remove(listener);

  /// The owner sent something to [key]: `sentKeyOf` of a row, or
  /// [sentKeyOfTerminal].
  void said(String key) {
    for (final listener in [..._listeners]) {
      listener(key);
    }
  }
}
