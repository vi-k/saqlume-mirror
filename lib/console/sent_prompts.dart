import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import '../core/model/agent_session.dart';
import '../core/model/conversation.dart';
import '../core/model/picker_questions.dart';

/// The prompts the window sent its sessions as the owner's, which the
/// conversation the helper keeps has not brought yet: its page shows them
/// at once, quiet, and the helper's own in their place once it has them.
/// «сейчас после нажатия на подсказку или после отправки промпта проходим
/// много времени, прежде чем он появится в беседе. делай оптимистичный
/// прогноз - ставь сразу, а потом уже проверяй» (the owner's task 99,
/// 2026-12-04). See the task's `design.md`.
///
/// A prompt is the helper's only through the session's hook
/// (`UserPromptSubmit`), and the helper says it with its next snapshot:
/// seconds, and a whole turn while the agent works.
final sentPrompts = SentPrompts();

/// Where [sentPrompts] keeps what a console of Claude Code sent, by the job
/// the console shows: the console knows no row.
String sentKeyOfJob(String job) => 'job $job';

/// Where [sentPrompts] keeps what was sent to [row]: its job's place for a
/// job of Claude Code; for the rest, codex's, its thread's
/// ([AgentSession.threadId]), its conversation's while the helper names no
/// thread, and the row's own until it has either ([sentKeyOfRow]). A codex
/// process keeps its row from thread to thread (`/new`, `/resume`), and what
/// was sent to one thread stays in it; a thread goes from its own row to
/// its process's and keeps what was sent to it.
String sentKeyOf(AgentSession row) =>
    switch ((row.jobId, row.threadId, row.conversation)) {
      (final job?, _, _) => sentKeyOfJob(job),
      (null, final thread?, _) => 'thread $thread',
      (null, null, final mark?) => 'conversation ${mark.key}',
      (null, null, null) => sentKeyOfRow(row),
    };

/// Where [sentPrompts] keeps what was sent to [row] before it has a
/// conversation: what is kept there moves to the conversation's place once
/// it does ([SentPrompts.move]).
String sentKeyOfRow(AgentSession row) => 'session ${row.id}';

/// One prompt the window sent, as its conversation's page shows it.
final class SentPrompt {
  SentPrompt._(this.entry, {this.images = 0});

  /// How many pictures went before its words ([withImageLabels]): the
  /// helper's prompt brings it with their marks or without them (task 282).
  final int images;

  /// The prompt as an entry of its conversation: its text as the helper
  /// would keep it ([sentText]), cut as it cuts one, at the moment it was
  /// sent.
  final ConversationEntry entry;

  DateTime get at => entry.at;
  String get text => entry.text;

  /// Whether it is a command (`/…`, `!…`): Claude Code's own commands
  /// never reach the conversation, and the page cannot tell them from a
  /// skill's, which do; one the helper has not brought goes quietly
  /// ([SentPrompts.expire]) instead of being said lost, [SentPrompts.patience]
  /// after it was sent, the agent at work or not: Claude Code runs its own
  /// at once, mid-turn too, and the page would keep one hanging for as long
  /// as the turn goes on (the owner's task 190, 2026-12-07).
  bool get command => _isCommand(text);
}

bool _isCommand(String text) => text.startsWith('/') || text.startsWith('!');

/// See [sentPrompts].
final class SentPrompts extends ChangeNotifier {
  SentPrompts({DateTime Function()? clock}) : clock = clock ?? DateTime.now;

  final DateTime Function() clock;

  final _of = <String, List<SentPrompt>>{};

  /// Whether the agent was at work when its page last looked, and since
  /// when it has seen it quiet ([seen]).
  final _atWork = <String, bool>{};
  final _quietSince = <String, DateTime>{};

  /// The helper's prompts [confirm] has gone through already, by key, and
  /// how many times each stands in the conversation: one brings a prompt
  /// sent once, and never another on the next read. Counted, not only
  /// kept: the helper dates its prompts to the millisecond, to the second
  /// those it kept over its restart, and two «yes» of one moment are two
  /// prompts. Kept past the read that brought them:
  /// a conversation read empty, or cut, and then whole again brings none of
  /// them twice. Let go once no read can take them ([_floorOfAll]), a key
  /// all of whose are so going as a whole, and past [usedMost] of a key,
  /// the oldest first: what is let go so is gone through as a whole up to
  /// its time ([_usedUntil]).
  final _used = <String, Map<ConversationEntry, int>>{};

  /// How many of the helper's prompts [_used] keeps of a key at the most.
  static const usedMost = 500;

  /// The time up to which, by key, every prompt of the helper's is gone
  /// through: that of the newest [_used] let go past [usedMost].
  final _usedUntil = <String, DateTime>{};

  /// The time of the newest of [_used], by key.
  final _usedNewest = <String, DateTime>{};

  /// What no read of any key takes, now or later: older than every prompt
  /// waiting, of any key, since [move] brings one to another key, and than
  /// any sent from now on ([slack]).
  DateTime _floorOfAll() {
    var oldest = clock();
    for (final waiting in _of.values) {
      if (waiting.firstOrNull?.at case final at? when at.isBefore(oldest)) {
        oldest = at;
      }
    }
    return oldest.subtract(slack);
  }

  /// The helper's prompt that brought a sent one, by the sent one's entry
  /// ([cameAs]).
  final _came = Expando<ConversationEntry>('came');

  /// The helper's prompt that brought the sent prompt shown as [entry]
  /// ([confirm]); null when none did, or [entry] is not a sent one's. The
  /// page carries its reader's place from the one to the other: what the
  /// agent answered in between is not where the reader stood.
  ConversationEntry? cameAs(ConversationEntry entry) => _came[entry];

  /// Everything of [key]'s, as if nothing was ever sent to it: for a case
  /// that writes to the window's book.
  @visibleForTesting
  void forget(String key) {
    _set(key, const []);
    _used.remove(key);
    _usedUntil.remove(key);
    _usedNewest.remove(key);
    _atWork.remove(key);
    _quietSince.remove(key);
    notifyListeners();
  }

  /// [_used] of [key], for tests.
  @visibleForTesting
  Map<ConversationEntry, int> usedOf(String key) => _used[key] ?? const {};

  /// How long a prompt sent waits for its hook once the agent is quiet
  /// before the page says it did not get there.
  static const patience = Duration(seconds: 30);

  /// How much earlier than the window's moment of sending the helper may
  /// date the prompt: one clock, but the hook's moment and the window's are
  /// taken apart.
  static const slack = Duration(seconds: 2);

  /// The most prompts kept waiting for one session: past them the oldest
  /// go. Far more than a turn takes: only a bound on what nothing brings.
  static const most = 100;

  /// The prompts sent to [key] the helper has not brought yet, the oldest
  /// first; a new list whenever they change.
  List<SentPrompt> of(String key) => _of[key] ?? const [];

  /// Says [text] was sent to [key] as the owner's prompt; the prompt, or
  /// null for nothing to show: an empty one. A command (`/…`, `!…`) is
  /// shown too, «делай команды тоже, без "не дошло"» (the owner, task 99,
  /// 2026-12-05): see [SentPrompt.command].
  ///
  /// [images]: how many pictures went before its words, [text] already
  /// marked with them ([withImageLabels]).
  SentPrompt? add(String key, String text, {int images = 0}) {
    final said = sentText(text);
    if (said == null) return null;
    final sent = SentPrompt._(
      ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text: said,
        at: clock(),
      ),
      images: images,
    );
    final now = [...of(key), sent];
    _set(key, now.length > most ? now.sublist(now.length - most) : now);
    notifyListeners();
    return sent;
  }

  /// Says [sent] never got to [key]'s session: the console never typed it.
  void drop(String key, SentPrompt sent) {
    final was = of(key);
    if (!was.contains(sent)) return;
    _set(key, [
      for (final each in was)
        if (!identical(each, sent)) each,
    ]);
    notifyListeners();
  }

  /// Takes off [key]'s prompts that [entries], its conversation as the
  /// helper keeps it, has brought. A prompt of the same text, dated no
  /// earlier than one was sent ([slack]), brings it, each one; a prompt
  /// that brings none of them then brings the oldest sent before it: Claude
  /// Code may keep a paste otherwise than the window typed it, and codex
  /// sends with it what stood in its composer. Without it the page would
  /// show the prompt twice, the helper's and the one that «did not get
  /// there». A command is brought by its own words alone, and brings
  /// nothing else: the owner may have typed it in the console. A picker's
  /// answer brings none: the owner gave it elsewhere.
  ///
  /// Each of the helper's prompts is gone through once ([_used]): the page
  /// reads the whole conversation again whenever it grows, and a prompt
  /// that brought one sent would bring the next on the next read.
  void confirm(String key, List<ConversationEntry> entries) {
    final waiting = of(key);
    final floor = (waiting.isEmpty ? clock() : waiting.first.at).subtract(
      slack,
    );
    final used = _used[key] ?? const {};
    final until = _usedUntil[key];
    final counted = <ConversationEntry, int>{};
    final heard = <ConversationEntry>[];
    for (final entry in entries) {
      if (entry.kind != ConversationEntryKind.prompt ||
          entry.at.isBefore(floor) ||
          (until != null && !entry.at.isAfter(until)) ||
          entry.text.contains(pickerQuestionStart)) {
        continue;
      }
      final times = counted[entry] = (counted[entry] ?? 0) + 1;
      if (times > (used[entry] ?? 0)) heard.add(entry);
    }
    _keep(key, used, counted);
    if (waiting.isEmpty || heard.isEmpty) return;
    final left = [...waiting];
    final unmatched = <ConversationEntry>[];
    for (final entry in heard) {
      final index = left.indexWhere(
        (sent) =>
            !entry.at.isBefore(sent.at.subtract(slack)) &&
            _brings(entry.text, sent.text, pictures: sent.images > 0),
      );
      if (index < 0) {
        unmatched.add(entry);
      } else {
        _came[left.removeAt(index).entry] = entry;
      }
    }
    for (final entry in unmatched) {
      if (_isCommand(entry.text)) continue;
      final index = left.indexWhere(
        (sent) => !sent.command && !entry.at.isBefore(sent.at.subtract(slack)),
      );
      if (index >= 0) _came[left.removeAt(index).entry] = entry;
    }
    if (left.length == waiting.length) return;
    _set(key, left);
    notifyListeners();
  }

  /// [used] of [key] with [counted] gone through now, and nothing of any
  /// key a read no longer takes: see [_used].
  void _keep(
    String key,
    Map<ConversationEntry, int> used,
    Map<ConversationEntry, int> counted,
  ) {
    final floor = _floorOfAll();
    for (final other in [..._usedNewest.keys]) {
      if (other != key && _usedNewest[other]!.isBefore(floor)) {
        _used.remove(other);
        _usedNewest.remove(other);
      }
    }
    _usedUntil.removeWhere((_, until) => until.isBefore(floor));
    final kept = <ConversationEntry, int>{
      for (final MapEntry(key: entry, value: times) in used.entries)
        if (!entry.at.isBefore(floor)) entry: times,
    };
    for (final MapEntry(key: entry, value: times) in counted.entries) {
      if (times > (kept[entry] ?? 0)) kept[entry] = times;
    }
    if (kept.length > usedMost) {
      final oldest = kept.keys.toList()..sort((a, b) => a.at.compareTo(b.at));
      for (final entry in oldest.take(kept.length - usedMost)) {
        kept.remove(entry);
        final until = _usedUntil[key];
        if (until == null || entry.at.isAfter(until)) {
          _usedUntil[key] = entry.at;
        }
      }
    }
    if (kept.isEmpty) {
      _used.remove(key);
      _usedNewest.remove(key);
    } else {
      _used[key] = kept;
      _usedNewest[key] = kept.keys
          .map((entry) => entry.at)
          .reduce((a, b) => a.isAfter(b) ? a : b);
    }
  }

  /// Says whether [key]'s agent is in its turn as its page sees it now:
  /// a prompt sent waits for its hook for as long as the turn goes on,
  /// Claude Code keeping it for the end of the turn. Its quiet is counted
  /// from when the page saw the turn end, not from a turn seen long ago;
  /// a page whose first look finds it quiet counts from the sending.
  void seen(String key, {required bool atWork}) {
    final was = _atWork[key];
    _atWork[key] = atWork;
    if (atWork) {
      _quietSince.remove(key);
    } else if (was == true) {
      _quietSince[key] = clock();
    }
  }

  /// When [sent] does not get there ([lost]), if nothing brings it and the
  /// agent does not work meanwhile; when a command goes ([expire]), if
  /// nothing brings it, whatever the agent does ([SentPrompt.command]).
  DateTime lostAt(String key, SentPrompt sent) {
    if (sent.command) return sent.at.add(patience);
    final quiet = _quietSince[key];
    final since = quiet != null && quiet.isAfter(sent.at) ? quiet : sent.at;
    return since.add(patience);
  }

  /// Moves what waits under [from] to [to]: a row's prompts to its
  /// conversation's place once it has one ([sentKeyOfRow]).
  void move(String from, String to) {
    final moving = of(from);
    if (moving.isEmpty || from == to) return;
    _of.remove(from);
    // What the page saw of the agent's turn goes with them: the same
    // session, seen under another name.
    if (!_atWork.containsKey(to)) {
      if (_atWork.remove(from) case final atWork?) _atWork[to] = atWork;
      if (_quietSince.remove(from) case final quiet?) _quietSince[to] = quiet;
    }
    _set(to, [...of(to), ...moving]..sort((a, b) => a.at.compareTo(b.at)));
    notifyListeners();
  }

  /// Whether [sent] did not get to [key]'s session, it seems: the agent
  /// has been quiet for [patience] since it was sent, or since it last
  /// worked, and nothing brought it; or its page said so ([hold]).
  bool lost(String key, SentPrompt sent) =>
      !sent.command && (held(sent) || _due(key, sent));

  /// Says the page showed [sent] lost, by a read of its conversation since
  /// it was due: it stays so until its hook comes, the agent going to work
  /// again is not its hook. A prompt only due, the page has not read
  /// since, is not held: the first look at a working agent finds it due.
  void hold(SentPrompt sent) {
    if (!sent.command) _lost.add(sent);
  }

  /// Whether the page said [sent] lost ([hold]).
  bool held(SentPrompt sent) => _lost.contains(sent);

  final _lost = Set<SentPrompt>.identity();

  /// Takes off [key]'s commands nothing brought by their [lostAt]; whether
  /// it took any.
  bool expire(String key, {DateTime? by}) {
    final was = of(key);
    final left = [
      for (final each in was)
        if (!each.command || !_due(key, each, by: by)) each,
    ];
    if (left.length == was.length) return false;
    _set(key, left);
    notifyListeners();
    return true;
  }

  bool _due(String key, SentPrompt sent, {DateTime? by}) =>
      (sent.command || _atWork[key] != true) &&
      !(by ?? clock()).isBefore(lostAt(key, sent));

  void _set(String key, List<SentPrompt> sent) {
    _lost.removeAll([
      for (final each in of(key))
        if (!sent.contains(each)) each,
    ]);
    if (sent.isEmpty) {
      _of.remove(key);
    } else {
      _of[key] = List.unmodifiable(sent);
    }
  }
}

/// Whether [kept], the helper's text of a prompt, is [sent]. A paste Claude
/// Code marks (`<pasted_content>`) the helper keeps with its marks, cut
/// with them, and the window reads it with them taken off and trimmed
/// ([unmarkPasted], `conversationEntriesFromJson`): [sent] trimmed brings
/// it, and a cut one, a little shorter than one of [sentLongest] for its
/// marks, brings what it begins.
///
/// A prompt sent with [pictures] is brought by its words with the marks of
/// the pictures taken off both: Claude Code's hook brings `[Image #1]` by a
/// number the window does not know, and codex's may bring none (task 282).
bool _brings(String kept, String sent, {bool pictures = false}) {
  final said = sentText(unmarkPasted(kept)) ?? '';
  if (_same(sent, said) || sent.trim() == said) return true;
  if (pictures && _unlabelled(sent) == _unlabelled(said)) return true;
  if (!said.endsWith('…') ||
      said.characters.length < sentLongest - _marksLongest) {
    return false;
  }
  return sent.trimLeft().startsWith(
    said.substring(0, said.length - 1).trimRight(),
  );
}

/// The mark the window gives a picture sent before a prompt's words, as
/// Claude Code shows one pasted, the number it gives unknown.
const imageLabel = '[Image #…]';

/// [text] as the window tells [SentPrompts] of it sent after [images]
/// pictures: a mark for each first ([imageLabel]), then the words.
String withImageLabels(String text, int images) {
  if (images <= 0) return text;
  final labels = List.filled(images, imageLabel).join(' ');
  return text.isEmpty ? labels : '$labels $text';
}

/// The marks of pictures, the window's ([imageLabel]) and Claude Code's.
final _imageLabels = RegExp(r'\[Image #(?:\d+|…)\]');

/// [text] with the marks of pictures taken off, and the spaces at its ends.
String _unlabelled(String text) => text.replaceAll(_imageLabels, '').trim();

/// How much of a cut prompt the marks of a paste may take, at the most:
/// `<pasted_content id="…">` and the new line after it, with room for a
/// long id.
const _marksLongest = 200;

/// Whether [sent] is [kept], the helper's text of a prompt: the same,
/// cut alike ([sentText]). A command run with `!` the helper keeps as the
/// shell's history has it: `!` and the command, no space between.
bool _same(String sent, String kept) =>
    sent == kept ||
    sent.startsWith('!') &&
        kept.startsWith('!') &&
        sent.substring(1).trimLeft() == kept.substring(1).trimLeft();

/// The most characters of a prompt the helper keeps
/// (`SessionSummary.longestAnswer`), counted as it counts them, by the
/// characters a reader sees.
const sentLongest = 20000;

/// [text] as the helper keeps a prompt of the owner's
/// (`SessionSummary.answerText`): its lines as written, `\r\n` and `\r`
/// a new line, control and format characters but tabs and new lines gone,
/// blank lines at the ends gone; past [sentLongest] characters cut, the
/// spaces at the cut trimmed and «…» after. Null for nothing left: the
/// helper keeps no prompt then.
String? sentText(String text) {
  final kept = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(_dropped, '');
  final lines = kept.split('\n');
  while (lines.isNotEmpty && lines.first.trim().isEmpty) {
    lines.removeAt(0);
  }
  while (lines.isNotEmpty && lines.last.trim().isEmpty) {
    lines.removeLast();
  }
  if (lines.isEmpty) return null;
  final whole = lines.join('\n');
  final characters = whole.characters;
  if (characters.length <= sentLongest) return whole;
  return '${characters.take(sentLongest - 1).toString().trim()}…';
}

/// What `CharacterSet.controlCharacters` holds, control and format
/// characters, but the tab and the new line the helper keeps.
final _dropped = RegExp(r'[^\t\n\P{Cc}]|\p{Cf}', unicode: true);
