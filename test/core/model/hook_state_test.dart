import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/formatting.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/hook_state.dart';
import 'package:saqlume/l10n/app_localizations.dart';

void main() {
  /// The state vocabulary exists twice — Swift reads the files, the panel draws
  /// the buttons — and both are held to one file. A state added on one side and
  /// forgotten on the other reaches the owner as a button offering to repair
  /// what is not installed.
  test('every hook state is in the fixture and the fixture invents none', () {
    final named = _words('hook-states.json', 'states');

    expect(
      named.toSet(),
      HookInstallationState.values
          .where((state) => state != HookInstallationState.unknown)
          .map((state) => state.name)
          .toSet(),
      reason: 'a hook state was added on one side and forgotten on the other',
    );
  });

  test('every repair reason is in the fixture and the fixture invents none', () {
    final named = _words('hook-repair-reasons.json', 'reasons');

    expect(
      named.toSet(),
      HookRepairReason.values
          .where((reason) => reason != HookRepairReason.unknown)
          .map((reason) => reason.name)
          .toSet(),
      reason: 'a repair reason was added on one side and forgotten on the other',
    );
  });

  test('every server state is in the fixture and the fixture invents none', () {
    final named = _words('mcp-server-states.json', 'states');

    expect(
      named.toSet(),
      McpServerState.values
          .where((state) => state != McpServerState.unknown)
          .map((state) => state.name)
          .toSet(),
      reason: 'a server state was added on one side and forgotten on the other',
    );
  });

  /// An earlier helper says nothing of the server, and that reads as not
  /// knowing rather than as «missing»: the card then says nothing about it.
  test('the server state is read beside the hook, unknown when unsaid', () {
    final hooks = HookState.listFromJson({
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'ready',
          'config_path': '/Users/owner/.codex/hooks.json',
          'mcp': 'installed',
        },
        {
          'vendor': 'claude',
          'state': 'ready',
          'config_path': '/Users/owner/.claude/settings.json',
        },
      ],
    });

    expect(hooks.first.mcp, McpServerState.installed);
    expect(hooks.last.mcp, McpServerState.unknown);
  });

  /// A word from a later helper reads as unknown rather than failing the page.
  /// The section then offers what it always offered — both presses — instead of
  /// showing nothing at all.
  test('a state this build has no case for reads as unknown', () {
    expect(HookInstallationState.fromWire('invented'), HookInstallationState.unknown);
    expect(HookInstallationState.fromWire(null), HookInstallationState.unknown);
    expect(HookRepairReason.fromWire('invented'), HookRepairReason.unknown);
  });

  test('reads what the helper says about each vendor', () {
    final hooks = HookState.listFromJson({
      'hooks': [
        {
          'vendor': 'claude',
          'state': 'needsRepair',
          'reasons': ['bridgeStale', 'eventsMissing'],
          'config_path': '/Users/owner/.claude/settings.json',
        },
        {
          'vendor': 'codex',
          'state': 'absent',
          'config_path': '/Users/owner/.codex/hooks.json',
        },
      ],
    });

    expect(hooks.first.vendor, AgentVendor.claude);
    expect(hooks.first.state, HookInstallationState.needsRepair);
    expect(hooks.first.reasons, [
      HookRepairReason.bridgeStale,
      HookRepairReason.eventsMissing,
    ]);
    expect(hooks.first.configPath, '/Users/owner/.claude/settings.json');
    expect(hooks.last.state, HookInstallationState.absent);
    expect(hooks.last.reasons, isEmpty);
  });

  /// The list arrives read-only, like everything else off the wire: one answer
  /// is read by the card for both vendors, and a reader that sorted it in place
  /// would sort it for everyone.
  test('the reasons of a hook cannot be rewritten by whoever reads them', () {
    final hooks = HookState.listFromJson({
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'needsRepair',
          'reasons': ['bridgeMissing'],
          'config_path': '/Users/owner/.codex/hooks.json',
        },
      ],
    });

    expect(
      () => hooks.first.reasons.add(HookRepairReason.bridgeStale),
      throwsUnsupportedError,
    );
    expect(() => hooks.add(hooks.first), throwsUnsupportedError);
  });

  /// The hooks stand and the phone guard beside them does not: the row says
  /// so in both languages, rather than a repair button with nothing beside it.
  test('a missing phone guard is read and has a line in both languages', () {
    final hooks = HookState.listFromJson({
      'hooks': [
        {
          'vendor': 'claude',
          'state': 'needsRepair',
          'reasons': ['guardMissing'],
          'config_path': '/Users/owner/.claude/settings.json',
        },
      ],
    });

    expect(hooks.first.reasons, [HookRepairReason.guardMissing]);
    for (final locale in const [Locale('en'), Locale('ru')]) {
      final words = lookupAppLocalizations(locale);
      final line = hookRepairReasonLabel(words, HookRepairReason.guardMissing);
      expect(line, isNotNull, reason: '$locale');
      expect(line, isNotEmpty, reason: '$locale');
      expect(
        line,
        isNot(words.settingsHookReasonEventsMissing),
        reason: '$locale: a sentence of its own',
      );
    }
  });

  /// An installation of a build before the tracker's guard (task 509).
  test('a missing tracker guard has a line of its own', () {
    for (final locale in const [Locale('en'), Locale('ru')]) {
      final words = lookupAppLocalizations(locale);
      final line = hookRepairReasonLabel(
        words,
        HookRepairReason.fromWire('trackerGuardMissing'),
      );
      expect(line, words.settingsHookReasonTrackerGuardMissing);
      expect(line, isNot(words.settingsHookReasonGuardMissing));
    }
  });

  /// An installation of a build before the file guard (task 579).
  test('a missing file guard has a line of its own', () {
    for (final locale in const [Locale('en'), Locale('ru')]) {
      final words = lookupAppLocalizations(locale);
      final line = hookRepairReasonLabel(
        words,
        HookRepairReason.fromWire('fileGuardMissing'),
      );
      expect(line, words.settingsHookReasonFileGuardMissing);
      expect(line, isNot(words.settingsHookReasonGuardMissing));
    }
  });

  /// An installation of a build before the guard of the user's message
  /// (task 612).
  test('a missing task guard has a line of its own', () {
    for (final (locale, said) in const [
      (Locale('en'), 'the task reminder is missing'),
      (Locale('ru'), 'без подсказки о задаче'),
    ]) {
      final line = hookRepairReasonLabel(
        lookupAppLocalizations(locale),
        HookRepairReason.fromWire('taskGuardMissing'),
      );
      expect(line, said);
    }
  });

  /// The hooks stand and Claude Code's status line does not run saqlume's
  /// bridge: the row says so in both languages, in its own words.
  test('a status line without saqlume is read and has a line in both '
      'languages', () {
    final hooks = HookState.listFromJson({
      'hooks': [
        {
          'vendor': 'claude',
          'state': 'needsRepair',
          'reasons': ['statusLineMissing'],
          'config_path': '/Users/owner/.claude/settings.json',
        },
      ],
    });

    expect(hooks.first.reasons, [HookRepairReason.statusLineMissing]);
    expect(
      hookRepairReasonLabel(
        lookupAppLocalizations(const Locale('en')),
        HookRepairReason.statusLineMissing,
      ),
      'limits are not read from the status line',
    );
    expect(
      hookRepairReasonLabel(
        lookupAppLocalizations(const Locale('ru')),
        HookRepairReason.statusLineMissing,
      ),
      'без лимитов из строки статуса',
    );
  });

  test('an answer that is not shaped like one is refused', () {
    expect(() => HookState.listFromJson(const {}), throwsFormatException);
    expect(
      () => HookState.listFromJson(const {
        'hooks': [
          {'vendor': 'codex', 'state': 'ready'},
        ],
      }),
      throwsFormatException,
    );
  });

  test('where the helper published saqlume-mcp is read three ways', () {
    // Task 455: a helper from before sends no key, one with nothing
    // published sends null, one with it the path.
    expect(
      McpServerPlace.fromJson(const {'hooks': []}),
      isA<McpServerUnsaid>(),
    );
    expect(
      McpServerPlace.fromJson(const {'hooks': [], 'mcp_server': null}),
      isA<McpServerUnpublished>(),
    );
    expect(
      McpServerPlace.fromJson(const {
        'hooks': [],
        'mcp_server': '/home/owner/alt/saqlume/bin/saqlume-mcp',
      }),
      const McpServerAt('/home/owner/alt/saqlume/bin/saqlume-mcp'),
    );
    for (final wrong in [7, 'saqlume-mcp', '']) {
      expect(
        () => McpServerPlace.fromJson({'hooks': [], 'mcp_server': wrong}),
        throwsFormatException,
        reason: '$wrong',
      );
    }
  });
}

List<String> _words(String file, String key) {
  final payload =
      jsonDecode(File('protocol/fixtures/$file').readAsStringSync())
          as Map<String, Object?>;
  return (payload[key]! as List).cast<String>();
}
