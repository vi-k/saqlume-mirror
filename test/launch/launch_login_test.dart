import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/launch/launch_login.dart';

/// The word a login goes by: the cases of `accountSlot(ofDirectory:)` from
/// `native/Tests/SaqlumeCoreTests/EphemeralArgumentClassifierTests.swift`,
/// written on the directory itself, and the edges the Swift rule decides
/// without a case of its own.
void main() {
  group('the word of a login', () {
    /// The owner keeps one login per alias: `c1` starts claude with
    /// `CLAUDE_SECURESTORAGE_CONFIG_DIR=~/.claude-auth-1`.
    test('is named the way the alias names it', () {
      expect(loginWord('/Users/owner/.claude-auth-1'), 'c1');
      expect(loginWord('/Users/owner/.claude-auth-3/'), 'c3');
      // A directory named for what it holds keeps its own word.
      expect(loginWord('/Users/owner/.claude-work'), 'work');
      expect(loginWord('/Users/owner/accounts/personal'), 'personal');
    });

    /// A value that would not read as a word on a row is not shown at all
    /// rather than shown cut or garbled.
    test('is not guessed at when the name cannot be read', () {
      expect(loginWord('/'), isNull);
      expect(loginWord(''), isNull);
      expect(loginWord('/Users/owner/.claude-auth-\u{7}'), isNull);
      expect(loginWord('/Users/owner/${'a' * 40}'), isNull);
      expect(loginWord('/Users/owner/work\u{2028}'), isNull);
      expect(loginWord('/Users/owner/wo\u{200B}rk'), isNull);
      expect(loginWord('/Users/owner/.claude-auth-a\u{AD}b'), isNull);
    });

    /// A prefix with nothing after it is the name, and only the first prefix
    /// that fits is taken off.
    test('takes one prefix off, and only when something is left', () {
      expect(loginWord('/Users/owner/.claude-'), 'claude-');
      expect(loginWord('/Users/owner/.claude'), 'claude');
      expect(loginWord('/Users/owner/.claude-auth-'), 'claude-auth-');
      expect(loginWord('/Users/owner/.claude-auth-claude-work'), 'claude-work');
      expect(loginWord('/Users/owner/..claude-auth-2'), 'c2');
    });

    /// Swift counts characters as a reader sees them: a letter with its
    /// accent is one.
    test('counts characters the way Swift does', () {
      final accented = 'e\u{301}' * 24;
      expect(loginWord('/Users/owner/$accented'), accented);
      expect(loginWord('/Users/owner/${accented}e\u{301}'), isNull);
      expect(loginWord('/Users/owner/.claude-auth-1\u{301}'), '1\u{301}');
      // A slash or a dot under an accent is another character.
      expect(loginWord('/Users/owner/.claude-auth-1/\u{301}x'), '1/\u{301}x');
      expect(
        loginWord('/Users/owner/.\u{301}claude-auth-4'),
        '.\u{301}claude-auth-4',
      );
    });

    /// Only ASCII digits make a number, and a number keeps its zeros.
    test('makes a bare number what the owner types', () {
      expect(loginWord('/Users/owner/.claude-auth-0042'), 'c0042');
      expect(loginWord('/Users/owner/.claude-auth-\u{663}'), '\u{663}');
      expect(loginWord('/Users/owner/7'), 'c7');
    });
  });

  group('a login', () {
    test('kept in a folder is started with that folder', () {
      const login = LaunchLogin(directory: '/Users/owner/.claude-auth-1');

      expect(login.storage, '/Users/owner/.claude-auth-1');
      expect(login.key, '/Users/owner/.claude-auth-1');
      expect(login.word, 'c1');
      expect(login.isShared, isFalse);
      expect(login.hidden, isFalse);
    });

    /// An empty variable pins Claude Code's shared Keychain entry even under
    /// a configuration directory; an absent one would not.
    test('shared is started with an empty storage folder', () {
      const login = LaunchLogin.shared;

      expect(login.directory, isNull);
      expect(login.storage, '');
      expect(login.key, '');
      expect(login.word, isNull);
      expect(login.isShared, isTrue);
    });

    test('is the same login while its folder and its hiding are', () {
      const login = LaunchLogin(directory: '/Users/owner/.claude-auth-1');

      expect(login.hiding(true), isNot(login));
      expect(login.hiding(true).hidden, isTrue);
      expect(login.hiding(true).directory, login.directory);
      expect(login.hiding(true).hiding(false), login);
      expect(login.hiding(false).hashCode, login.hashCode);
      expect(LaunchLogin.shared.hiding(true).isShared, isTrue);
    });
  });
}
