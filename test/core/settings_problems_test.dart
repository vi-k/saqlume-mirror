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

  test('Telegram on without a token: what comes first', () {
    expect(title('needs'), 'Telegram is not on');
    expect(
      body({'kind': 'needs', 'key': 'telegram.on', 'needs': 'telegram_token'}),
      "settings.conf, line 5: telegram.on. First save the bot's token in "
      "saqlume's Settings.",
    );
  });
}
