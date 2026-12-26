import 'dart:io';

import '../core/platform/host_commands.dart';
import '../shared/fnv.dart';
import 'codex_draft.dart';
import 'console_launch.dart';
import 'saqlume_run_bin.dart';

/// The shells whose history the bottom terminal keeps by folder; any other
/// shares the owner's own.
enum ShellKind { zsh, bash, fish, other }

/// By the last part of [shell]'s path: `/opt/homebrew/bin/fish` is fish.
ShellKind shellKindOf(String shell) =>
    switch (shell.split('/').where((part) => part.isNotEmpty).lastOrNull) {
      'zsh' => ShellKind.zsh,
      'bash' => ShellKind.bash,
      'fish' => ShellKind.fish,
      _ => ShellKind.other,
    };

/// The name of a project folder's place: FNV-1a of its path, as sixteen
/// hexadecimal digits.
///
/// The spec asked for the first sixteen digits of SHA-256; Dart has none
/// without the `crypto` package, and the window adds no packages. FNV-1a
/// already names folders in the agents block, and two folders of one machine
/// do not meet in 64 bits.
String shellFolderKey(String folder) => fnv1a64(folder);

/// The private OSC a stub reports a saved command with:
/// `ESC ] 7700 ; <token> ; <base64 of the command> ; <base64 of $PWD> BEL`,
/// the folder the command was given in: `cd my` belongs to the folder it was
/// typed in, not to the one it leads to. bash leaves the folder out when it
/// could not mark where the command started.
const historyOsc = '7700';

/// The private OSC a stub reports the line at its prompt with:
/// `ESC ] 7701 ; <token> ; <the line> BEL`, its newlines as `\n` and its
/// other control characters made visible. zsh's does before every redraw of
/// the line, fish's on [askLineKey]. What the screen shows after the prompt
/// is not the line: a right prompt and a suggestion stand there too.
const inputOsc = '7701';

/// The private OSC a stub reports the folder its shell stands in with, at
/// every prompt: `ESC ] 7702 ; <token> ; <base64 of $PWD> BEL`. The host's
/// answer is polled and lags a `cd` by up to a poll; this one comes with
/// the prompt the `cd` leads to.
const folderOsc = '7702';

/// The key fish's stub reports its line on, Control-Option-Shift-F12 as
/// xterm sends it: fish has no hook on the line's redraws, so it is asked.
/// Nobody presses it at a prompt, and one who does reports nothing visible.
const askLineKey = '\x1b[24;8~';

/// Where the stubs of one project folder's bottom terminals live:
/// `<root>/shells/<key>/`, with the folder's path in `path` for the eye.
///
/// A shell's own history is its job's, under `<root>/jobs/<job>/`, and the
/// project's is the app's book: the place holds no history.
final class ShellPlace {
  const ShellPlace({
    required this.directory,
    required this.folder,
    required this.kind,
    required this.visual,
  });

  final String directory;
  final String folder;
  final ShellKind kind;

  /// Codex's `$VISUAL` in these shells: [codexVisual].
  final String visual;
}

/// The place of [folder] under [root], made if it is not there, its `path`
/// and its shell's stubs, written anew every time: a stub of an older build
/// is replaced by this one's. zsh gets three, bash `bashrc`, fish
/// `saqlume.fish`.
///
/// zsh is pointed at the place by `ZDOTDIR`, and reads the stubs there in
/// place of the owner's files; each stub reads the owner's file of its name.
/// `.zshrc` gives `ZDOTDIR` back to the owner, so `.zlogin` and every child
/// shell are his, and sets the history file last: `/etc/zshrc` sets it
/// whatever it was, and so may his own `.zshrc`. zsh reads the history after
/// all of its startup files, so the shell comes up with its job's.
///
/// Every stub, after the owner's files, marks the prompt and the command
/// with OSC 133 (A, B, C, D), as iTerm2 and VS Code do, and reports each
/// command the shell keeps in its history with [historyOsc].
///
/// Each also wraps `codex` in a function that hands it [codexEditorScript]
/// as its `$VISUAL`, written here to `<root>/shells/codex-editor`, unless the
/// owner has a `codex` function of his own. The function starts codex
/// without `SAQLUME_RUN_BIN` (`shellEnvironment`).
ShellPlace prepareShellPlace({
  required String root,
  required String folder,
  required ShellKind kind,
}) {
  final directory = '$root/shells/${shellFolderKey(folder)}';
  Directory(directory).createSync(recursive: true);
  File('$directory/path').writeAsStringSync('$folder\n');
  if (kind == ShellKind.zsh) {
    File('$directory/.zshenv').writeAsStringSync(_zshenv(directory));
    File('$directory/.zprofile').writeAsStringSync(_zprofile);
    File('$directory/.zshrc').writeAsStringSync(_zshrc);
  }
  if (kind == ShellKind.bash) {
    File('$directory/bashrc').writeAsStringSync(_bashrc);
  }
  if (kind == ShellKind.fish) {
    File('$directory/saqlume.fish').writeAsStringSync(_fish);
  }
  File(codexEditorPath(root)).writeAsStringSync(codexEditorScript);
  return ShellPlace(
    directory: directory,
    folder: folder,
    kind: kind,
    visual: codexVisual(root),
  );
}

/// [text] as one word of zsh: in single quotes, a quote in it closed,
/// escaped and opened again.
String _quoted(String text) => "'${text.replaceAll("'", r"'\''")}'";

String _zshenv(String directory) =>
    '''
# Saqlume's bottom terminal: zsh reads this in place of ~/.zshenv.
# The token, the history file and codex's editor are the stubs' own: no
# child sees them.
typeset -g _saqlume_token=\$SAQLUME_TOKEN _saqlume_histfile=\$SAQLUME_HISTFILE
typeset -g _saqlume_drafts=\$SAQLUME_DRAFTS _saqlume_visual=\$SAQLUME_EDITOR
unset SAQLUME_TOKEN SAQLUME_HISTFILE SAQLUME_DRAFTS SAQLUME_EDITOR
_saqlume_dot=\$HOME
[[ -r \$HOME/.zshenv ]] && source \$HOME/.zshenv
# A .zshenv that names its own ZDOTDIR keeps the owner's other files there.
if [[ \$ZDOTDIR != ${_quoted(directory)} ]]; then _saqlume_dot=\$ZDOTDIR; ZDOTDIR=${_quoted(directory)}; fi
''';

const _zprofile = r'''
[[ -r $_saqlume_dot/.zprofile ]] && source $_saqlume_dot/.zprofile
''';

const _zshrc = r'''
# From here on zsh is the owner's: .zlogin and every child shell read his.
ZDOTDIR=$_saqlume_dot
unset _saqlume_dot
[[ -r $ZDOTDIR/.zshrc ]] && source $ZDOTDIR/.zshrc
(( SAVEHIST > 0 )) || SAVEHIST=1000
unsetopt share_history
setopt inc_append_history
typeset -g _saqlume_ran= _saqlume_line=
typeset -g _saqlume_a=$'%{\e]133;A\a%}' _saqlume_b=$'%{\e]133;B\a%}'
# Last of the hooks: sees the line as zsh will judge it for its file.
_saqlume_add() {
  local line=${1%$'\n'}
  _saqlume_line=
  [[ -o hist_ignore_space && $line == ' '* ]] && return 0
  [[ -n $HISTORY_IGNORE && $line == ${~HISTORY_IGNORE} ]] && return 0
  _saqlume_line=$line
  return 0
}
_saqlume_preexec() {
  _saqlume_ran=1
  printf '\e]133;C\a'
  [[ -n $_saqlume_line ]] && printf '\e]7700;%s;%s;%s\a' $_saqlume_token "$(printf %s "$_saqlume_line" | /usr/bin/base64)" "$(printf %s "$PWD" | /usr/bin/base64)"
  _saqlume_line=
}
# First, while $? is still the command's.
_saqlume_status() {
  local code=$?
  [[ -n $_saqlume_ran ]] && printf '\e]133;D;%s\a' $code
  _saqlume_ran=
}
# Last, after whatever builds the owner's prompt.
_saqlume_prompt() {
  PS1=${PS1#"$_saqlume_a"}
  PS1=${PS1%"$_saqlume_b"}
  PS1=$_saqlume_a$PS1$_saqlume_b
  printf '\e]7702;%s;%s\a' $_saqlume_token "$(printf %s "$PWD" | /usr/bin/base64)"
}
# The line itself, not what the screen shows after the prompt; on a
# continuation line, after the lines of the command given before it.
_saqlume_report_line() {
  print -rn -- $'\e]7701;'$_saqlume_token\;${(V)PREBUFFER}${(V)BUFFER}$'\a'
}
autoload -Uz add-zle-hook-widget
add-zle-hook-widget line-pre-redraw _saqlume_report_line
zshaddhistory_functions+=(_saqlume_add)
preexec_functions+=(_saqlume_preexec)
precmd_functions=(_saqlume_status $precmd_functions _saqlume_prompt)
# codex hands its draft to Saqlume's editor, which keeps it over a quit and
# hands on to the owner's; a codex of the owner's own is left alone. It goes
# without SAQLUME_RUN_BIN: a codex started here may start codex's shared
# server, which would hand it to every thread, of the window or not.
if [[ -n $_saqlume_drafts ]]; then
  if (( ! $+functions[codex] )); then
    function codex {
      SAQLUME_VISUAL=${VISUAL-} SAQLUME_DRAFTS=$_saqlume_drafts VISUAL=$_saqlume_visual /usr/bin/env -u SAQLUME_RUN_BIN codex "$@"
    }
    : > $_saqlume_drafts/codex-editor
  else
    rm -f $_saqlume_drafts/codex-editor
  fi
fi
# Last: /etc/zshrc sets HISTFILE whatever it was, and so may his .zshrc.
HISTFILE=$_saqlume_histfile
''';

/// bash runs `--rcfile` only when not a login shell, so the stub reads first
/// what a login shell would: `/etc/profile`, then the first of the owner's
/// three. `PROMPT_COMMAND` writes the command at once, and reports it when
/// the history grew by it: `HISTCONTROL` and `HISTIGNORE` have had their
/// say. The `DEBUG` trap marks the command's start once a line, and only
/// when the owner has no trap of his own there.
const _bashrc = r'''
# Saqlume's bottom terminal: bash reads this in place of ~/.bashrc.
# The token, the history file and codex's editor are the stub's own: no
# child sees them.
_saqlume_token=$SAQLUME_TOKEN
_saqlume_histfile=$SAQLUME_HISTFILE
_saqlume_drafts=$SAQLUME_DRAFTS
_saqlume_visual=$SAQLUME_EDITOR
unset SAQLUME_TOKEN SAQLUME_HISTFILE SAQLUME_DRAFTS SAQLUME_EDITOR
if [ -r /etc/profile ]; then . /etc/profile; fi
if [ -r ~/.bash_profile ]; then . ~/.bash_profile
elif [ -r ~/.bash_login ]; then . ~/.bash_login
elif [ -r ~/.profile ]; then . ~/.profile
fi
shopt -s histappend
_saqlume_a='\[\e]133;A\a\]'
_saqlume_b='\[\e]133;B\a\]'
_saqlume_re='^ *([0-9]+)[* ] (.*)$'
_saqlume_seen=
_saqlume_ran=
_saqlume_waiting=
_saqlume_pwd=
_saqlume_status() {
  local code=$? last
  [ -n "$_saqlume_ran" ] && printf '\033]133;D;%s\007' "$code"
  _saqlume_ran=
  _saqlume_waiting=
  history -a
  last=$(HISTTIMEFORMAT=; builtin history 1)
  if [[ $last =~ $_saqlume_re ]]; then
    if [ -n "$_saqlume_seen" ] && [ "${BASH_REMATCH[1]}" -gt "$_saqlume_seen" ]; then
      if [ -n "$_saqlume_pwd" ]; then
        printf '\033]7700;%s;%s;%s\007' "$_saqlume_token" "$(printf %s "${BASH_REMATCH[2]}" | /usr/bin/base64)" "$(printf %s "$_saqlume_pwd" | /usr/bin/base64)"
      else
        printf '\033]7700;%s;%s\007' "$_saqlume_token" "$(printf %s "${BASH_REMATCH[2]}" | /usr/bin/base64)"
      fi
    fi
    _saqlume_pwd=
    _saqlume_seen=${BASH_REMATCH[1]}
  else
    _saqlume_seen=${_saqlume_seen:-0}
  fi
  return $code
}
_saqlume_prompt() {
  PS1=${PS1#"$_saqlume_a"}
  PS1=${PS1%"$_saqlume_b"}
  PS1=$_saqlume_a$PS1$_saqlume_b
  printf '\033]7702;%s;%s\007' "$_saqlume_token" "$(printf %s "$PWD" | /usr/bin/base64)"
  _saqlume_waiting=1
}
_saqlume_debug() {
  if [ -n "$_saqlume_waiting" ] && [ "$BASH_COMMAND" != _saqlume_status ]; then
    _saqlume_waiting=
    _saqlume_ran=1
    _saqlume_pwd=$PWD
    printf '\033]133;C\007'
  fi
}
PROMPT_COMMAND="_saqlume_status${PROMPT_COMMAND:+; $PROMPT_COMMAND}; _saqlume_prompt"
[ -z "$(trap -p DEBUG)" ] && trap _saqlume_debug DEBUG
# codex hands its draft to Saqlume's editor, which keeps it over a quit and
# hands on to the owner's; a codex of the owner's own is left alone. It goes
# without SAQLUME_RUN_BIN: a codex started here may start codex's shared
# server, which would hand it to every thread, of the window or not.
if [ -n "$_saqlume_drafts" ]; then
  if ! declare -F codex >/dev/null; then
    function codex {
      SAQLUME_VISUAL=${VISUAL-} SAQLUME_DRAFTS=$_saqlume_drafts VISUAL=$_saqlume_visual /usr/bin/env -u SAQLUME_RUN_BIN codex "$@"
    }
    : > "$_saqlume_drafts/codex-editor"
  else
    rm -f "$_saqlume_drafts/codex-editor"
  fi
fi
# Last: the owner's files may name a history file of their own.
HISTFILE=$_saqlume_histfile
''';

/// fish runs it after its own config, by `-C`. Its history is named by
/// `fish_history` and keeps itself; a command with a leading space or in
/// private mode is not kept, and is not reported.
const _fish = r'''
# Saqlume's bottom terminal: fish runs this after its own config.
set -g _saqlume_token $SAQLUME_TOKEN
set -g _saqlume_drafts $SAQLUME_DRAFTS
set -g _saqlume_visual $SAQLUME_EDITOR
set -e SAQLUME_TOKEN SAQLUME_DRAFTS SAQLUME_EDITOR
if functions -q fish_prompt
    functions -c fish_prompt _saqlume_owner_prompt
else
    function _saqlume_owner_prompt
        printf '> '
    end
end
function fish_prompt
    printf '\e]7702;%s;%s\a' $_saqlume_token (printf '%s' $PWD | /usr/bin/base64 | string join '')
    printf '\e]133;A\a'
    _saqlume_owner_prompt
    printf '\e]133;B\a'
end
function _saqlume_preexec --on-event fish_preexec
    printf '\e]133;C\a'
    if not set -q fish_private_mode; and not string match -q -- ' *' $argv[1]
        printf '\e]7700;%s;%s;%s\a' $_saqlume_token (printf '%s' $argv[1] | /usr/bin/base64 | string join '') (printf '%s' $PWD | /usr/bin/base64 | string join '')
    end
end
function _saqlume_postexec --on-event fish_postexec
    printf '\e]133;D;%s\a' $status
end
# The line itself, not what the screen shows after the prompt: asked.
function _saqlume_report_line
    set -l line "$(commandline | string join '\n')"
    set line "$(string replace -ra '[\x00-\x1f\x7f]' '?' -- "$line")"
    printf '\e]7701;%s;%s\a' $_saqlume_token "$line"
end
# fish 4 names keys; fish 3 binds what the terminal sends.
set -l _saqlume_key ctrl-alt-shift-f12
string match -qr '^[0-3]\.' -- $version; and set _saqlume_key \e\[24\;8~
for mode in default insert visual
    bind -M $mode $_saqlume_key _saqlume_report_line
end
# codex hands its draft to Saqlume's editor, which keeps it over a quit and
# hands on to the owner's; a codex of the owner's own is left alone. It goes
# without SAQLUME_RUN_BIN: a codex started here may start codex's shared
# server, which would hand it to every thread, of the window or not.
if test -n "$_saqlume_drafts"
    if not functions -q codex
        function codex
            /usr/bin/env -u SAQLUME_RUN_BIN SAQLUME_VISUAL="$VISUAL" SAQLUME_DRAFTS=$_saqlume_drafts VISUAL=$_saqlume_visual codex $argv
        end
        true > $_saqlume_drafts/codex-editor
    else
        rm -f $_saqlume_drafts/codex-editor
    end
end
''';

/// The whole environment of a bottom terminal before its history's variable,
/// in this order: HOME, USER, LOGNAME, SHELL, PATH, TERM, COLORTERM, LANG,
/// TMPDIR, on Linux the login session's variables ([session], from
/// `loginSessionEnvironment`: without them `xdg-open` and `systemctl --user`
/// fail here), SSH_AUTH_SOCK when the session has an ssh agent ([sshAgent],
/// from `launchdSshAgent`), and SAQLUME_RUN_BIN when the helper has laid out its
/// `saqlume-run` ([runBin], from `saqlumeRunBin`).
///
/// What a terminal of the system gives its shell, and nothing the app was
/// started with: the rest is the owner's login shell's to build, as in any
/// terminal. The app may have been started by an agent, and that agent's
/// variables would follow every command typed here.
///
/// SAQLUME_RUN_BIN is the one of the window's own: a script typed here
/// queues its heavy runs through it. The stubs leave it to the shell, and
/// take it away from `codex` alone.
Map<String, String> shellEnvironment({
  required String home,
  required String user,
  required String shell,
  required String path,
  required String language,
  required String temporary,
  String? sshAgent,
  String? runBin,
  Map<String, String> session = const {},
}) => {
  'HOME': home,
  'USER': user,
  'LOGNAME': user,
  'SHELL': shell,
  'PATH': path,
  'TERM': 'xterm-256color',
  'COLORTERM': 'truecolor',
  'LANG': language,
  'TMPDIR': temporary,
  ...withoutSshAgent(session),
  'SSH_AUTH_SOCK': ?sshAgent,
  saqlumeRunBinVariable: ?runBin,
};

/// Where a shell keeps the history of its own that ↑ goes through: zsh and
/// bash in [directory], fish under [fish] in its own data folder.
typedef ShellHistory = ({String directory, String fish});

/// A job's: `<root>/jobs/<job>/`, `saqlume_job_<job>`.
ShellHistory jobShellHistory(String root, String job) =>
    (directory: '$root/jobs/$job', fish: 'saqlume_job_$job');

/// A terminal's of the window, one with no agent: `<root>/terminals/<id>/`,
/// `saqlume_terminal_<id>`.
ShellHistory terminalShellHistory(String root, String id) =>
    (directory: '$root/terminals/$id', fish: 'saqlume_terminal_$id');

/// The bottom terminal's of a terminal of the window while codex is in it:
/// `<root>/terminals/<id>/bottom/`, `saqlume_terminal_<id>_bottom`.
ShellHistory terminalBottomHistory(String root, String id) => (
  directory: '$root/terminals/$id/bottom',
  fish: 'saqlume_terminal_${id}_bottom',
);

/// The name of a terminal of the window: `t` and eight hexadecimal digits,
/// never a job's name. It names a directory and fish's history, and only a
/// name of this shape reaches either.
bool isTerminalId(String? text) => text != null && _terminalId.hasMatch(text);

final _terminalId = RegExp(r'^t[0-9a-f]{8}$');

/// [place]'s shell in its folder, or at [home] when the folder is gone, with
/// [base], [token] and the history [own]: zsh `-l` with `ZDOTDIR` and
/// `SAQLUME_HISTFILE`, bash `--rcfile <place>/bashrc -i` with
/// `SAQLUME_HISTFILE`, fish `-l -C 'source <place>/saqlume.fish'` with
/// `fish_history`, each with `SAQLUME_TOKEN`, and `SAQLUME_DRAFTS` and
/// `SAQLUME_EDITOR` for codex's draft (`codex_draft.dart`); another shell
/// `-l` and [base] alone. The history's directory is made here.
///
/// bash is told its history file as zsh is, not by `HISTFILE`: the owner's
/// profile may set that one, and the stub sets it after.
ConsoleSpawn shellSpawn({
  required String shell,
  required ShellPlace place,
  required ShellHistory own,
  required String token,
  required String home,
  required Map<String, String> base,
  required int columns,
  required int rows,
}) {
  final there = Directory(place.folder).existsSync();
  if (place.kind case ShellKind.zsh || ShellKind.bash || ShellKind.fish) {
    Directory(own.directory).createSync(recursive: true);
  }
  // The folder codex's draft passes through, and its editor: see
  // `codex_draft.dart`.
  final drafts = {
    'SAQLUME_DRAFTS': own.directory,
    'SAQLUME_EDITOR': place.visual,
  };
  return ConsoleSpawn(
    executable: shell,
    arguments: switch (place.kind) {
      ShellKind.bash => ['--rcfile', '${place.directory}/bashrc', '-i'],
      ShellKind.fish => [
        '-l',
        '-C',
        'source ${_fishWord('${place.directory}/saqlume.fish')}',
      ],
      ShellKind.zsh || ShellKind.other => const ['-l'],
    },
    workingDirectory: there ? place.folder : home,
    environment: Map.unmodifiable({
      ...base,
      ...switch (place.kind) {
        ShellKind.zsh => {
          'ZDOTDIR': place.directory,
          'SAQLUME_HISTFILE': '${own.directory}/.zsh_history',
          'SAQLUME_TOKEN': token,
          ...drafts,
        },
        ShellKind.bash => {
          'SAQLUME_HISTFILE': '${own.directory}/.bash_history',
          'SAQLUME_TOKEN': token,
          ...drafts,
        },
        ShellKind.fish => {
          'fish_history': own.fish,
          'SAQLUME_TOKEN': token,
          ...drafts,
        },
        ShellKind.other => const <String, String>{},
      },
    }),
    columns: columns,
    rows: rows,
  );
}

/// [text] as one word of fish: in single quotes, a backslash and a quote in
/// it escaped.
String _fishWord(String text) =>
    "'${text.replaceAll(r'\', r'\\').replaceAll("'", r"\'")}'";

/// Takes away the history of every job under [root] that [jobExists] says
/// is gone, and fish's of it under [fishData]: at the app's start, before
/// any shell.
void sweepJobHistories(
  String root, {
  required bool Function(String job) jobExists,
  String? fishData,
}) {
  void delete(FileSystemEntity entry) {
    try {
      entry.deleteSync(recursive: true);
    } on FileSystemException {
      // Taken by something else meanwhile: the next start sweeps again.
    }
  }

  final jobs = Directory('$root/jobs');
  if (jobs.existsSync()) {
    for (final entry in jobs.listSync(followLinks: false)) {
      final job = entry.path.split('/').last;
      if (!isJobName(job) || !jobExists(job)) delete(entry);
    }
  }
  if (fishData == null || !Directory(fishData).existsSync()) return;
  final fishJob = RegExp(r'^saqlume_job_(.+)_history$');
  for (final entry in Directory(fishData).listSync(followLinks: false)) {
    final name = entry.path.split('/').last;
    if (fishJob.firstMatch(name) case final match? when !jobExists(match[1]!)) {
      delete(entry);
    }
  }
}

/// Takes away the history of every terminal under [root] that [kept] does not
/// name, and fish's of it under [fishData]: at the app's start, before any
/// shell. A terminal closed takes its history with it.
void sweepTerminalHistories(
  String root, {
  required Set<String> kept,
  String? fishData,
}) {
  void delete(FileSystemEntity entry) {
    try {
      entry.deleteSync(recursive: true);
    } on FileSystemException {
      // Taken by something else meanwhile: the next start sweeps again.
    }
  }

  final terminals = Directory('$root/terminals');
  if (terminals.existsSync()) {
    for (final entry in terminals.listSync(followLinks: false)) {
      if (!kept.contains(entry.path.split('/').last)) delete(entry);
    }
  }
  if (fishData == null || !Directory(fishData).existsSync()) return;
  // A terminal's own, or its bottom terminal's: see [terminalBottomHistory].
  final fishTerminal = RegExp(r'^saqlume_terminal_(.+?)(?:_bottom)?_history$');
  for (final entry in Directory(fishData).listSync(followLinks: false)) {
    final name = entry.path.split('/').last;
    if (fishTerminal.firstMatch(name) case final match?
        when !kept.contains(match[1]!)) {
      delete(entry);
    }
  }
}

/// Takes away every place under [root] whose `path` does not read or names a
/// folder no longer on the disk: at the app's start, before any shell. A
/// folder on a volume that is not mounted is not gone: the project on an
/// external disk keeps its history until the disk is back.
void sweepShellPlaces(String root) {
  final shells = Directory('$root/shells');
  if (!shells.existsSync()) return;
  for (final entry in shells.listSync(followLinks: false)) {
    if (entry is! Directory) continue;
    String? folder;
    try {
      folder = File('${entry.path}/path').readAsStringSync().trimRight();
    } on FileSystemException {
      folder = null;
    }
    if (folder != null &&
        folder.isNotEmpty &&
        (Directory(folder).existsSync() || onAnAbsentVolume(folder))) {
      continue;
    }
    try {
      entry.deleteSync(recursive: true);
    } on FileSystemException {
      // Taken by something else meanwhile: the next start sweeps again.
    }
  }
}

/// `/Volumes/<name>/…` while `/Volumes/<name>` is not there; never on
/// Linux (`HostCommands.onAnAbsentVolume`).
bool onAnAbsentVolume(String folder) =>
    HostCommands.current.onAnAbsentVolume(folder);
