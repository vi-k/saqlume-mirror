import 'package:flutter/foundation.dart';
// Characters as Swift counts them. The package comes with Flutter and is
// reached through the widgets library, which exports it whole.
import 'package:flutter/widgets.dart' show Characters, StringCharacters;

/// The word the helper shows on a row for a login kept in [directory]:
/// `accountSlot(ofDirectory:)` of `AgentRecognizer.swift`, letter for letter.
///
/// The directory's last component without its leading dots, the prefix
/// every such directory shares taken off: `.claude-auth-1` is `1`,
/// `.claude-work` is `work`. A bare number would read as a count on the row,
/// so it becomes what the owner types to start it: `c1`. A name that is
/// empty, longer than 24 characters or holds a control character or a line
/// break is no word, and null says so. Characters are counted as Swift
/// counts them, one for a letter with its accents.
String? loginWord(String directory) {
  var name = directory.characters
      .split(_slash)
      .lastWhere((part) => part.isNotEmpty, orElse: () => Characters.empty);
  while (name.startsWith(_dot)) {
    name = name.skip(1);
  }
  for (final prefix in _prefixes) {
    if (!name.startsWith(prefix)) continue;
    final rest = name.skip(prefix.length);
    if (rest.isNotEmpty) name = rest;
    break;
  }
  final word = name.string;
  if (word.isEmpty || name.length > 24 || word.contains(_unreadable)) {
    return null;
  }
  return _number.hasMatch(word) ? 'c$word' : word;
}

final _slash = Characters('/');
final _dot = Characters('.');
final _prefixes = [Characters('claude-auth-'), Characters('claude-')];

/// Foundation's `CharacterSet.controlCharacters` (Cc and Cf) and
/// `CharacterSet.newlines`, whose two separators are neither.
final _unreadable = RegExp(r'[\p{Cc}\p{Cf}\u2028\u2029]', unicode: true);
final _number = RegExp(r'^[0-9]+$');

/// A login sessions are started with: the folder Claude Code keeps it in,
/// or none for the shared one.
///
/// Claude Code finds a login's Keychain entry by the text of its folder, so
/// the folder is kept exactly as it was chosen. See decision 2 of
/// `docs/records/2026-10-17-one-window-step-3-plan.md`.
@immutable
final class LaunchLogin {
  const LaunchLogin({this.directory, this.hidden = false});

  /// The login Claude Code signs in with when it is told no folder.
  static const shared = LaunchLogin();

  /// Null: the shared login.
  final String? directory;

  /// On the list in the settings, but not in the new session dialog.
  final bool hidden;

  /// `CLAUDE_SECURESTORAGE_CONFIG_DIR` for it: the path, or empty.
  ///
  /// Empty rather than absent: an empty value pins the shared Keychain entry
  /// even when a configuration folder is set, and an absent one would not.
  String get storage => directory ?? '';

  /// The rule's word; null for the shared login.
  String? get word => switch (directory) {
    final directory? => loginWord(directory),
    null => null,
  };

  /// What memory names it by: the path, or '' for the shared login.
  String get key => directory ?? '';

  bool get isShared => directory == null;

  LaunchLogin hiding(bool hidden) =>
      LaunchLogin(directory: directory, hidden: hidden);

  @override
  bool operator ==(Object other) =>
      other is LaunchLogin &&
      other.directory == directory &&
      other.hidden == hidden;

  @override
  int get hashCode => Object.hash(directory, hidden);

  @override
  String toString() =>
      'LaunchLogin(${directory ?? 'shared'}${hidden ? ', hidden' : ''})';
}
