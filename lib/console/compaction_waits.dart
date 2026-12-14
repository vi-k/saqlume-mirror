import 'dart:async';

import '../core/model/agent_session.dart';
import '../core/model/conversation.dart';
import 'held_sends.dart';
import 'sent_prompts.dart';

/// What the window does of the owner's compaction (`/compact`): the agent
/// drops what is typed while it goes on — Claude Code 2.1.346 put no
/// prompt of the window's in its queue, codex takes one for steering
/// (openai/codex#9524) — and the prompt said «не дошло» half a minute
/// later. «во время /compact промпт не уходит и висит потом ошибкой.
/// можем ли мы показывать, что идёт компакт. и после завершения
/// отправлять промпт?» (the owner's task 318, 2026-12-14).
///
/// Told each snapshot ([saw]), it tells [HeldSends] which sessions compact,
/// and a prompt of the Conversation due meanwhile waits for the end. One
/// the window gave before it heard of the compaction — the snapshot comes
/// seconds after the hook, and a compaction may begin and end between two
/// — goes again once, [grace] after the end, if the session's conversation
/// has not brought it.
final compactionWaits = CompactionWaits(held: heldSends, sent: sentPrompts);

/// See [compactionWaits].
final class CompactionWaits {
  CompactionWaits({
    required this.held,
    required this.sent,
    this.read,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final HeldSends held;
  final SentPrompts sent;
  final DateTime Function() clock;

  /// A session's conversation, by the key its row carries
  /// (`AppController.conversation`); null when the helper could not say.
  /// Told at the start; with none, nothing goes again.
  Future<List<ConversationEntry>?> Function(String key)? read;

  /// How long after a compaction's end a prompt typed in it waits before
  /// it goes again: the agent that did queue it says it by its hook at
  /// once, and the helper's snapshot brings it within seconds.
  static const grace = Duration(seconds: 5);

  /// How far before a compaction's start a prompt given is taken for one
  /// typed in it: the hook stamps the start after the owner's Enter on
  /// `/compact`, and the window's Enter follows its giving. Its end is
  /// taken as the hook stamps it: what the window gives after it heard of
  /// the end is no prompt dropped. One the agent took all the same is
  /// brought by its conversation, and does not go again.
  static const before = Duration(seconds: 2);

  /// The end of the last compaction gone through, by session.
  final _done = <String, DateTime>{};

  /// The wakes set for compactions not yet past their [grace], by session.
  final _wakes = <String, Timer>{};

  /// The sessions as the window's last snapshot has them.
  var _rows = const <String, AgentSession>{};

  /// Says the sessions of the window's snapshot now.
  void saw(List<AgentSession> sessions) {
    _rows = {for (final row in sessions) row.id: row};
    held.compacting({
      for (final row in sessions)
        if (row.compactingSince != null) row.id,
    });
    for (final row in sessions) {
      final span = row.lastCompaction;
      if (span == null || row.compactingSince != null) continue;
      if (_done[row.id] case final done? when !span.endedAt.isAfter(done)) {
        continue;
      }
      final wait = span.endedAt.add(grace).difference(clock());
      if (wait > Duration.zero) {
        _wakes[row.id] ??= Timer(wait, () {
          _wakes.remove(row.id);
          if (_rows[row.id] case final now?) _goneThrough(now);
        });
        continue;
      }
      _goneThrough(row);
    }
    _done.removeWhere((id, _) => !_rows.containsKey(id));
  }

  /// Sends again what [row]'s last compaction dropped, once.
  void _goneThrough(AgentSession row) {
    final span = row.lastCompaction;
    if (span == null) return;
    _done[row.id] = span.endedAt;
    final gone = held.goneWithin(
      row.id,
      span.startedAt.subtract(before),
      span.endedAt,
    );
    if (gone.isEmpty) return;
    unawaited(_again(row, gone));
  }

  /// [gone] of [row] that its conversation, read now, has not brought:
  /// out of the book of prompts sent, then given again, the first first.
  Future<void> _again(AgentSession row, List<GoneSend> gone) async {
    final key = sentKeyOf(row);
    final mark = row.conversation;
    final read = this.read;
    if (mark == null || read == null) return;
    final entries = await read(mark.key);
    // Not known whether it got there: never twice.
    if (entries == null) return;
    sent.confirm(key, entries);
    final again = <HeldSend>[];
    for (final each in gone) {
      final waiting = _waitingOf(key, each);
      if (waiting == null) continue;
      sent.note?.call(
        'sent $key: ${wordPrint(waiting.text)} dropped in a compaction, again',
      );
      sent.drop(key, waiting);
      again.add(each.send);
    }
    // One by one, as the prompts that waited the compaction out go.
    held.again(row.id, again);
  }

  /// The prompt [key] still waits for that [each] gave: its words, given
  /// within [SentPrompts.slack] of it. Never a command (`/…`, `!…`): no
  /// conversation brings it, so whether it got there is not known, and
  /// `/compact` itself, given from the field, would go twice — the owner's
  /// trial of 2026-12-14, «я отправил /compact и сразу за ним hi. но
  /// что-то как будто пошло не так».
  SentPrompt? _waitingOf(String key, GoneSend each) {
    final text = sentText(
      withImageLabels(each.send.text, each.send.images.length),
    );
    for (final waiting in sent.of(key)) {
      if (!waiting.command &&
          waiting.text == text &&
          waiting.at.difference(each.at).abs() <= SentPrompts.slack) {
        return waiting;
      }
    }
    return null;
  }
}
