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

  test('Telegram on without a token: what comes first', () {
    expect(title('needs'), 'Telegram is not on');
    expect(
      body({'kind': 'needs', 'key': 'telegram.on', 'needs': 'telegram_token'}),
      "settings.conf, line 5: telegram.on. First save the bot's token in "
      "saqlume's Settings.",
    );
  });
}
