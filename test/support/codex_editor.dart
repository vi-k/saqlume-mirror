import 'dart:io';

import 'package:saqlume/console/codex_draft.dart';
import 'package:saqlume/console/shell_terminal.dart';

import 'fake_console_pty.dart';

/// Codex in [terminal] of [world], wrapped as a terminal of the window
/// wraps it: on Ctrl-G its editor, the window's script, gets the draft
/// [composer] gives at that moment, null for codex letting Ctrl-G pass, as
/// it does under a list. What the script hands the window is the draft
/// whole, as codex wrote it into the editor's file
/// (`codex_draft.dart`).
void codexHandsItsDraft(
  FakeConsoleWorld world,
  ShellTerminal terminal,
  FakeConsolePty pty,
  String? Function() composer,
) {
  File('${terminal.directory}/$codexDraftWrapped').writeAsStringSync('');
  pty.onWrite = (text) {
    if (text != codexEditorKey) return;
    final draft = composer();
    if (draft == null) return;
    final file = File('${terminal.directory}/codex-seed.md')
      ..writeAsStringSync(draft);
    final result = Process.runSync(
      '/bin/sh',
      [codexEditorPath(world.shellRoot), file.path],
      environment: {'SAQLUME_DRAFTS': terminal.directory},
    );
    if (result.exitCode != 0) throw StateError('${result.stderr}');
  };
}
