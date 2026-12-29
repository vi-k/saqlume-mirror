import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings_problems.dart';
import 'package:saqlume/l10n/app_localizations_en.dart';

/// What the banner says of a wrong line of the settings file (task 558).
void main() {
  final words = AppLocalizationsEn();

  String? body(Map<String, Object?> json) =>
      SettingsProblems.tryFromJson({'id': 'one', 'line': 5, ...json})
          ?.body(words);

  test('a line without its sign: what its setting had stays', () {
    expect(
      body({'kind': 'malformed', 'key': 'runs.at_once', 'kept': '1'}),
      'settings.conf, line 5: it should read «runs.at_once = value». '
      'In force as before: 1.',
    );
    expect(
      body({'kind': 'malformed', 'count': 2}),
      startsWith(
        'settings.conf, line 5: it should read «key = value». '
        'The line changes nothing. ',
      ),
    );
  });

  String? title(String kind) =>
      SettingsProblems.tryFromJson({'id': 'one', 'kind': kind})?.title(words);

  test('a setting the owner alone changes: where', () {
    expect(title('owner_only'), 'Only you change this setting');
    expect(
      body({'kind': 'owner_only', 'key': 'agents.run_commands'}),
      'settings.conf, line 5: agents.run_commands. The line changes nothing: '
      "this setting is changed in saqlume's Settings.",
    );
  });

  /// The window's own settings (task 561): a weight goes by hundreds, and a
  /// list is told with a sample to write it by.
  test('a weight and the two lists: what they may be', () {
    String? said(Map<String, Object?> allowed) => body({
      'kind': 'not_allowed',
      'key': 'k',
      'found': 'x',
      'kept': 'y',
      'allowed': allowed,
    });
    expect(
      said({'kind': 'steps', 'from': 100, 'to': 900.0, 'step': 100}),
      contains('k is a whole number from 100 to 900 in steps of 100,'),
    );
    expect(
      said({
        'kind': 'parts',
        'options': ['state', 'branch', 'folder'],
      }),
      contains(
        'k is a list like ["state", "-branch"], where the minus hides, of: '
        'state, branch, folder,',
      ),
    );
    expect(
      said({
        'kind': 'chart_rows',
        'options': ['processor', 'memory'],
        'to': 6,
      }),
      contains(
        'k is a list of rows 1 to 6 like ["1 processor memory", '
        '"-2 none none"], where the minus hides; charts: processor, memory,',
      ),
    );
  });

  test('colours: what they may be', () {
    expect(
      body({
        'kind': 'not_allowed',
        'key': 'queues.colours',
        'found': '["plaid ~/work#main"]',
        'kept': '[]',
        'allowed': {'kind': 'colours'},
      }),
      contains('is a list like ["blue processes"], a colour, a space and'),
    );
  });

  /// Task 564: two lines name one shortcut.
  test('a shortcut another has, and what one may be', () {
    Map<String, Object?> taken(String kept) => {
      'kind': 'taken',
      'key': 'keys.history',
      'found': '"cmd+t"',
      'other': 'keys.terminal',
      'kept': kept,
    };
    expect(
      body(taken('"cmd+y"')),
      'settings.conf, line 5: keys.history is cmd+t, which keys.terminal has '
      'already. In force as before: cmd+y.',
    );
    expect(body(taken('""')), endsWith('It has no shortcut now.'));
    expect(
      body({
        'kind': 'not_allowed',
        'key': 'keys.history',
        'found': '"alt+y"',
        'kept': '"cmd+y"',
        'allowed': {'kind': 'shortcut'},
      }),
      contains(
        'keys.history is cmd with a letter, a digit or F1 to F12, such as '
        'shift+cmd+n,',
      ),
    );
  });

  test('Telegram on without a token: what comes first', () {
    expect(title('needs'), 'Telegram is not on');
    expect(
      body({'kind': 'needs', 'key': 'telegram.on', 'needs': 'telegram_token'}),
      "settings.conf, line 5: telegram.on. First save the bot's token in "
      "saqlume's Settings.",
    );
  });
}
