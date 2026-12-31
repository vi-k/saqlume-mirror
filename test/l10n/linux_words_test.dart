import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The words the window says on Linux instead of the Mac's (task 421): each
/// Mac key below has a Linux key beside it in both languages, the Linux text
/// names nothing Linux has not got, and it asks for what the Mac key asks
/// for. The window picks the Linux key where it is said, by `keysAreLinux`.
///
/// Two keys are not `<key>Linux`: «Show in Finder» of a file's menu takes the
/// window menu's «Show in File Manager», and the one refusal of the tracker
/// that names the Mac's git has a sentence of its own on Linux rather than a
/// second copy of the whole `trackerRefused`.
const pairs = {
  'memoryChartExplanation': 'memoryChartExplanationLinux',
  'stopProcessChildren': 'stopProcessChildrenLinux',
  'stopRowChildren': 'stopRowChildrenLinux',
  'settingsSleepDescription': 'settingsSleepDescriptionLinux',
  'settingsLanguageDescription': 'settingsLanguageDescriptionLinux',
  'settingsHelperDescription': 'settingsHelperDescriptionLinux',
  'settingsHookAgentMissing': 'settingsHookAgentMissingLinux',
  'settingsTelegramDescription': 'settingsTelegramDescriptionLinux',
  'settingsRemoveDescription': 'settingsRemoveDescriptionLinux',
  'settingsRemoveButton': 'settingsRemoveButtonLinux',
  'uninstallTitle': 'uninstallTitleLinux',
  'trackerRoutineHold': 'trackerRoutineHoldLinux',
  'trackerRoutineOnlyAway': 'trackerRoutineOnlyAwayLinux',
  'trackerRoutineStands': 'trackerRoutineStandsLinux',
  'trackerRoutineWhy': 'trackerRoutineWhyLinux',
  'trackerGitMissing': 'trackerGitMissingLinux',
  'processOrphanedFact': 'processOrphanedFactLinux',
  'ruleHelperStalledWatches': 'ruleHelperStalledWatchesLinux',
  'ruleBatteryLowWatches': 'ruleBatteryLowWatchesLinux',
  'ruleNetworkGoneWatches': 'ruleNetworkGoneWatchesLinux',
  'machineRowThermalExplanation': 'machineRowThermalExplanationLinux',
  'machineRowSwapExplanation': 'machineRowSwapExplanationLinux',
  'machineRowNetworkExplanation': 'machineRowNetworkExplanationLinux',
  'failureAdbAnotherNetwork': 'failureAdbAnotherNetworkLinux',
  'failureAdbPolicyBlocked': 'failureAdbPolicyBlockedLinux',
  'settingsActionLogDescription': 'settingsActionLogDescriptionLinux',
  'settingsCodeEditorNone': 'settingsCodeEditorNoneLinux',
  'settingsConsoleFontDescription': 'settingsConsoleFontDescriptionLinux',
  'loadCardIdleAway': 'loadCardIdleAwayLinux',
  'loadCardLowered': 'loadCardLoweredLinux',
  'loadCardStands': 'loadCardStandsLinux',
  'loadCardStandsTill': 'loadCardStandsTillLinux',
  'reasonBatteryLow': 'reasonBatteryLowLinux',
  'reasonBatteryLowPast': 'reasonBatteryLowPastLinux',
  'reasonBatteryOnCharger': 'reasonBatteryOnChargerLinux',
  // The lid (task 113); a release Plasma leaves awake has its own
  // `…AwakeLinux` beside each, said only on Linux.
  'sleepLidUnsupported': 'sleepLidUnsupportedLinux',
  'settingsLidHoldExplanation': 'settingsLidHoldExplanationLinux',
  'ruleLidHoldEndingWatches': 'ruleLidHoldEndingWatchesLinux',
  'ruleLidHoldBrokenWatches': 'ruleLidHoldBrokenWatchesLinux',
  'reasonLidHoldReleasedOnBattery': 'reasonLidHoldReleasedOnBatteryLinux',
  'reasonLidHoldReleasedOnHeat': 'reasonLidHoldReleasedOnHeatLinux',
  'reasonLidHoldReleasedOnTime': 'reasonLidHoldReleasedOnTimeLinux',
  'reasonLidHoldBroken': 'reasonLidHoldBrokenLinux',
  'machineRowLidExplanation': 'machineRowLidExplanationLinux',
  // The two that are not `<key>Linux`.
  'menuRevealInFinder': 'menuRevealInFileManager',
  'trackerRefused': 'trackerNoGitLinux',
};

/// The Linux keys with no Mac key beside them: the end of a removal, where
/// the Mac's app goes to the Trash itself (task 640).
const linuxOnly = {
  'uninstallMoveDataQuitsLinux',
  'settingsRemovedIntegrationsLinux',
};

/// The Linux keys that say a folder the Mac's text spells out or has not got.
const withFolder = {'settingsActionLogDescriptionLinux'};

/// What a Linux text must not name: the Mac and what only the Mac has.
/// «Mac» as a word of its own, so that «machine» and the helper's code
/// `macRestarted` pass.
final forbidden = [
  RegExp(r'\bMac\b'),
  RegExp('macOS', caseSensitive: false),
  RegExp('launchd', caseSensitive: false),
  RegExp('Finder'),
  RegExp('Keychain', caseSensitive: false),
  RegExp(r'[Сс]вязк\S* ключей'),
  RegExp(r'Объект\S* входа'),
  RegExp('Login Items', caseSensitive: false),
  RegExp(r'\bDock\b'),
  RegExp('Xcode', caseSensitive: false),
  RegExp('Homebrew', caseSensitive: false),
  RegExp('xcode-select', caseSensitive: false),
  RegExp('~/Library'),
];

Map<String, Object?> _arb(String language) =>
    jsonDecode(File('lib/l10n/app_$language.arb').readAsStringSync())
        as Map<String, Object?>;

/// The arguments of [message] at its top level: `{count}`, the `why` of
/// `{why, select, …}`, and not the `{length}` inside a branch.
Set<String> placeholders(String message) {
  final names = <String>{};
  var depth = 0;
  for (var i = 0; i < message.length; i++) {
    switch (message[i]) {
      case '{':
        if (depth == 0) {
          final end = message.indexOf(RegExp('[,}]'), i + 1);
          names.add(message.substring(i + 1, end).trim());
        }
        depth++;
      case '}':
        depth--;
    }
  }
  return names;
}

/// The branches of a top-level `select` or `plural` in [message]: the words
/// before each `{` one level in.
Set<String> branches(String message) {
  final names = <String>{};
  var depth = 0;
  var word = StringBuffer();
  for (var i = 0; i < message.length; i++) {
    final char = message[i];
    if (char == '{') {
      if (depth == 1) {
        names.add(word.toString().trim().split(RegExp(r'[\s,]+')).last);
      }
      depth++;
      word = StringBuffer();
    } else if (char == '}') {
      depth--;
      word = StringBuffer();
    } else if (depth == 1) {
      word.write(char);
    }
  }
  return names;
}

List<String> _forbiddenIn(String text) => [
  for (final word in forbidden)
    if (word.firstMatch(text) case final found?) found[0]!,
];

void main() {
  final en = _arb('en');
  final ru = _arb('ru');
  final languages = {'en': en, 'ru': ru};

  test('every Linux key stands in both languages', () {
    for (final linux in {...pairs.values, ...linuxOnly}) {
      for (final MapEntry(key: language, value: arb) in languages.entries) {
        expect(arb[linux], isA<String>(), reason: '$linux in $language');
      }
    }
  });

  test('the Linux texts name nothing of the Mac', () {
    for (final linux in {...pairs.values, ...linuxOnly}) {
      for (final MapEntry(key: language, value: arb) in languages.entries) {
        expect(
          _forbiddenIn(arb[linux]! as String),
          isEmpty,
          reason: '$linux in $language',
        );
      }
    }
  });

  test('a Linux text asks for what its Mac text asks for', () {
    for (final MapEntry(key: mac, value: linux) in pairs.entries) {
      for (final MapEntry(key: language, value: arb) in languages.entries) {
        final macText = arb[mac]! as String;
        final linuxText = arb[linux]! as String;
        final reason = '$mac → $linux in $language';
        if (mac == 'trackerRefused') {
          // One branch of the Mac's select, said on its own.
          expect(placeholders(linuxText), isEmpty, reason: reason);
          continue;
        }
        expect(placeholders(linuxText), {
          ...placeholders(macText),
          if (withFolder.contains(linux)) 'folder',
        }, reason: reason);
        expect(branches(linuxText), branches(macText), reason: reason);
      }
      // What gen-l10n reads the arguments by.
      if (mac == 'trackerRefused') continue;
      Set<String> declared(String key) => {
        ...?((en['@$key'] as Map<String, Object?>?)?['placeholders']
                as Map<String, Object?>?)
            ?.keys,
      };
      expect(declared(linux), {
        ...declared(mac),
        if (withFolder.contains(linux)) 'folder',
      }, reason: '@$linux');
    }
  });

  test('no key said only on Linux names anything of the Mac', () {
    final linuxKeys = [
      for (final key in en.keys)
        if (!key.startsWith('@') && key.endsWith('Linux')) key,
    ];
    expect(
      linuxKeys,
      containsAll(pairs.values.where((k) => k.endsWith('Linux'))),
    );
    for (final key in linuxKeys) {
      for (final MapEntry(key: language, value: arb) in languages.entries) {
        expect(arb[key], isA<String>(), reason: '$key in $language');
        expect(
          _forbiddenIn(arb[key]! as String),
          isEmpty,
          reason: '$key in $language',
        );
      }
    }
  });
}
