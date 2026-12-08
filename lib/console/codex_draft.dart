import 'dart:async';
import 'dart:io';

import 'console_launch.dart';

/// What the owner typed into codex's composer and did not send, carried
/// over a quit of the app. Codex keeps no draft of its own once its window
/// ends, and a quit ends every codex window in a terminal of the window; its
/// conversation goes on in codex's server and comes back by `codex resume`,
/// the draft with it. See
/// `docs/records/2026-10-23-codex-draft-kept-at-quit-report.md`.
///
/// Codex hands its draft whole — pastes spelled out, new lines and all — to
/// the editor of `$VISUAL` on Ctrl-G, and takes back what the editor leaves
/// in the file when it exits with 0 (`launch_external_editor` in
/// `codex-rs/tui/src/app/input.rs`). In a terminal of the window, codex's
/// `$VISUAL` is [codexEditorScript]: the stubs wrap `codex` in a function
/// that hands it that, and the owner's own editor to fall back on.
///
/// The script and the window talk by files in the terminal's own folder:
/// [codexDraftAsk] asks for the draft, which the script copies to
/// [codexDraftTaken]; [codexDraftPut] holds a draft to give back, which the
/// script writes into codex's file and deletes. With neither, Ctrl-G is the
/// owner's, and opens the owner's editor.
const codexEditorScript = r'''
# Saqlume: codex's $VISUAL in a terminal of the window. Asked by the window,
# it copies codex's draft out, or puts a kept one in; otherwise it opens the
# owner's own editor.
dir=${SAQLUME_DRAFTS-}
file=
for file; do :; done
if [ -n "$dir" ] && [ -n "$file" ]; then
  if [ -f "$dir/codex-draft.ask" ]; then
    rm -f "$dir/codex-draft.ask"
    cp "$file" "$dir/codex-draft.part" && mv "$dir/codex-draft.part" "$dir/codex-draft.txt"
    exit 0
  fi
  if [ -f "$dir/codex-draft.put" ]; then
    # What the owner typed meanwhile stays, after the kept draft.
    if [ -s "$file" ]; then
      { cat "$dir/codex-draft.put"; printf '\n'; cat "$file"; } > "$file.saqlume" && mv "$file.saqlume" "$file"
    else
      cp "$dir/codex-draft.put" "$file"
    fi
    rm -f "$dir/codex-draft.put"
    exit 0
  fi
fi
editor=${SAQLUME_VISUAL:-${EDITOR-}}
if [ -z "$editor" ]; then
  echo 'Cannot open external editor: set $VISUAL or $EDITOR before starting Codex.' >&2
  exit 1
fi
eval "exec $editor \"\$@\""
''';

/// Where [codexEditorScript] lives: `<root>/shells/codex-editor`.
String codexEditorPath(String root) => '$root/shells/codex-editor';

/// Codex's `$VISUAL` for [codexEditorScript] under [root]: `/bin/sh` and the
/// script's path, quoted as codex splits it (`shlex`) and as git's `sh -c`
/// does — `Application Support` has a space.
String codexVisual(String root) =>
    "/bin/sh '${codexEditorPath(root).replaceAll("'", r"'\''")}'";

/// The file the stub leaves in a terminal's own folder when its `codex` is
/// the wrapped one: without it Ctrl-G would open the owner's editor, or
/// codex's complaint of none, rather than hand the draft over.
const codexDraftWrapped = 'codex-editor';

/// The window asks for the draft.
const codexDraftAsk = 'codex-draft.ask';

/// The draft asked for, as codex handed it.
const codexDraftTaken = 'codex-draft.txt';

/// A kept draft for the script to put into codex's composer.
const codexDraftPut = 'codex-draft.put';

/// Ctrl-G: codex's `open_external_editor`.
const codexEditorKey = '\x07';

/// Whether the `codex` of the shell in [directory] hands its draft to
/// [codexEditorScript].
bool codexDraftReachable(String directory) =>
    File('$directory/$codexDraftWrapped').existsSync();

/// The draft of the codex in the terminal whose own folder is [directory],
/// asked by Ctrl-G typed through [type]: its text, empty for an empty
/// composer, or null when codex did not hand it over [within] — a list or a
/// question over the composer, a `codex` not wrapped. Codex keeps the draft
/// as it was: the editor leaves the file alone.
Future<String?> takeCodexDraft(
  String directory,
  void Function(String keys) type, {
  required Duration within,
  Duration step = const Duration(milliseconds: 50),
}) async {
  final ask = File('$directory/$codexDraftAsk');
  final taken = File('$directory/$codexDraftTaken');
  try {
    if (taken.existsSync()) taken.deleteSync();
    ask.writeAsStringSync('');
  } on FileSystemException {
    return null;
  }
  type(codexEditorKey);
  for (var waited = Duration.zero; ; waited += step) {
    if (taken.existsSync()) {
      try {
        final text = taken.readAsStringSync();
        taken.deleteSync();
        return text;
      } on FileSystemException {
        return null;
      }
    }
    if (waited >= within) break;
    await Future<void>.delayed(step);
  }
  // Not taken: a Ctrl-G of the owner's later is the owner's.
  try {
    if (ask.existsSync()) ask.deleteSync();
  } on FileSystemException {
    // Gone already.
  }
  return null;
}

/// Gives [text] back to the codex in the terminal whose own folder is
/// [directory]: Ctrl-G typed through [type] every [step] until the script
/// has put it into codex's composer, and true then. Codex lets Ctrl-G pass
/// for up to a second after it first shows its composer, and while a list
/// is over it; the keys it lets pass are gone, not kept for later, and those
/// typed while its editor runs pass too, so a Ctrl-G it takes opens no
/// second editor (probe of 2026-10-23,
/// `2026-10-23-codex-draft-given-back-reopens-a-list-report.md`). Not
/// taken [within], or not written, the draft is withdrawn, and false: a
/// Ctrl-G of the owner's later opens the owner's editor.
Future<bool> giveCodexDraft(
  String directory,
  String text,
  void Function(String keys) type, {
  required Duration within,
  Duration step = const Duration(milliseconds: 100),
}) async {
  final put = File('$directory/$codexDraftPut');
  try {
    put.writeAsStringSync(text);
  } on FileSystemException {
    return false;
  }
  for (var waited = Duration.zero; ; waited += step) {
    if (!put.existsSync()) return true;
    if (waited >= within) break;
    type(codexEditorKey);
    await Future<void>.delayed(step);
  }
  try {
    put.deleteSync();
  } on FileSystemException {
    // Taken just now after all.
    return true;
  }
  return false;
}

/// Whether the draft [giveCodexDraft] left in [directory] is in codex's
/// composer now: the script deletes it as it puts it there.
bool codexDraftGiven(String directory) =>
    !File('$directory/$codexDraftPut').existsSync();

/// The drafts kept over a quit, by conversation: `<thread>.txt` in
/// [directory], `<root>/codex-drafts/`. Only a name [isThreadId] takes
/// reaches a path.
final class CodexDrafts {
  const CodexDrafts(this.directory);

  final String directory;

  /// Keeps [text] as [thread]'s draft; an empty one drops it.
  void keep(String thread, String text) {
    if (!isThreadId(thread)) return;
    if (text.trim().isEmpty) return drop(thread);
    try {
      Directory(directory).createSync(recursive: true);
      File('$directory/$thread.txt').writeAsStringSync(text);
    } on FileSystemException {
      // Not kept: the draft is lost as it would be with no Saqlume.
    }
  }

  /// [thread]'s kept draft, or null.
  String? of(String thread) {
    if (!isThreadId(thread)) return null;
    try {
      final text = File('$directory/$thread.txt').readAsStringSync();
      return text.isEmpty ? null : text;
    } on FileSystemException {
      return null;
    }
  }

  /// Forgets [thread]'s draft: it is back in its composer.
  void drop(String thread) {
    if (!isThreadId(thread)) return;
    try {
      File('$directory/$thread.txt').deleteSync();
    } on FileSystemException {
      // None was kept.
    }
  }
}
