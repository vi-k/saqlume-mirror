/// Claude Code's screens as it draws them, seen live on 2.1.347 (task 346):
/// each takes the screen over, with bracketed paste on, as it is on every
/// one of them.
library;

const _rule = '────────────────────────────────────────';

/// The input line and the words in it: a solid rule, then `❯` in the first
/// column. The rule under it and the footer come after the words.
String claudePromptWith([String words = '']) =>
    '\x1b[?2004h\x1b[2J\x1b[H⏺ stub answer\r\n\r\n$_rule\r\n❯ $words';

/// The empty input line, what is written next standing in it.
final claudePrompt = claudePromptWith();

/// The input line as Claude Code 2.1.358 draws it whole, seen live on
/// 2026-12-25 (task 473): [words], one line, between two rules, the footer
/// under them, and the cursor after the words. [hint] is what it says faint
/// in an empty line, its first letter lit as the cursor.
String claudePromptBox([String words = '', String hint = '']) =>
    '${claudePromptWith(words)}'
    '${hint.isEmpty ? '' : '\x1b[7m${hint[0]}\x1b[27m\x1b[2m'
              '${hint.substring(1)}\x1b[22m'}'
    '\r\n$_rule\r\n  ⏵⏵ auto mode on (shift+tab to cycle)'
    '\x1b[4;${3 + words.length}H';

/// What Claude Code 2.1.358 shows while an unloaded session comes up, seen
/// live on 2026-12-27 (task 572): its last words over a drawn input line that
/// takes nothing yet, bracketed paste off.
const claudeWaking =
    'Waking session 009336f6…\r\n\x1b[?1049h\x1b[2J\x1b[H\x1b[?25l'
    '⏺ stub answer\r\n\r\n\x1b[2m$_rule\x1b[0m\r\n\x1b[2m❯\x1b[0m\r\n'
    '\x1b[2m$_rule\x1b[0m\r\n\x1b[2m  Session is starting, showing its '
    'transcript until then · ctrl+z to detach\x1b[0m';

String _screen(List<String> lines) =>
    '\x1b[?2004h\x1b[2J\x1b[H${lines.join('\r\n')}';

/// The menu of a limit reached: a paste does nothing, Enter takes «Stop».
final claudeLimitMenu = _screen([
  '❯ hi',
  "  ⎿  You've hit your weekly limit · resets Dec 18 at 9:36am",
  '',
  '▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔',
  '  What do you want to do?',
  '',
  '  ❯ 1. Stop and wait for limit to reset',
  '    2. Wait here, then continue automatically',
  '    3. Switch to usage credits',
  '',
  '  enter to confirm · esc to cancel',
]);

/// The agent's question: a paste goes into its third way as the answer.
final claudeAsks = _screen([
  '❯ go',
  '',
  _rule,
  '  Ask · Pick',
  '',
  '  Which one?',
  '',
  '  ❯ 1. One',
  '       first',
  '    2. Two',
  '       second',
  '    3. Type something else',
  '',
  '  ↑/↓ to navigate · enter to select · esc to cancel',
]);

/// A tool asking to be allowed.
final claudePermission = _screen([
  '❯ go',
  '',
  _rule,
  ' Bash command',
  '',
  ' Do you want to proceed?',
  ' ❯ 1. Yes',
  '   2. Yes, and always allow access to /tmp from this project',
  '   4. No',
  '',
  ' tab to amend · esc to cancel',
]);

/// The search over the prompts sent, its own `↑ 5 more` among them.
final claudeSearch = _screen([
  '❯ go',
  '',
  _rule,
  '  Search prompts · everywhere',
  '    ↑ 5 more',
  '    2m ago   hi',
  '  ❯ 13s ago  hello there',
  '  ⌕ Filter history…',
  '  ↑/↓ to navigate · enter to use · esc to cancel',
]);

/// The whole transcript (ctrl+o), a rule over its footer.
final claudeTranscript = _screen([
  '❯ go',
  '',
  '⏺ stub answer',
  '',
  _rule,
  '  Showing detailed transcript · ctrl+o to toggle · ? for shortcuts',
]);

/// Input lines other than the plain one, by what they are.
final claudePrompts = {
  'empty, the rule and the footer under it': _screen([
    _rule,
    '❯ ',
    _rule,
    '  ⏵⏵ auto mode on (shift+tab to cycle)',
  ]),
  'shell mode': _screen([_rule, '! ls', _rule, '  ! for shell mode']),
  'a session with a name': _screen([
    '──────────────────────── probe-name ─',
    '❯ ',
    _rule,
  ]),
  'several lines': _screen([_rule, '❯ one', '  two', '  three', _rule]),
  'commands offered over it': _screen([
    '  ❯ /model       Switch model',
    '    /mobile      Show QR code',
    _rule,
    '❯ /mo',
    _rule,
  ]),
  'a draft taller than its room': _screen([
    '─── ↑ 6 more ───────────────────────────',
    '  word word word word word word word',
    '  word word word word',
    _rule,
    '  ⏸ manual mode on',
  ]),
  'opened over a permission by typing': _screen([
    ' Do you want to proceed?',
    '   1. Yes',
    '   4. No',
    '',
    '  Send or clear your message to answer · ctrl+s to stash',
    _rule,
    '❯ some words',
    _rule,
  ]),
  'the window too low for the rule under it': _screen([_rule, '❯ ']),
};

/// Screens with no input line, by what they are.
final claudeDialogs = {
  'the limit': claudeLimitMenu,
  "the agent's question": claudeAsks,
  'a permission': claudePermission,
  'the search over prompts': claudeSearch,
  'the transcript': claudeTranscript,
};
