import 'dart:math' as math;

import '../core/model/conversation.dart';

/// What the window has read of each session's own conversation, asked of the
/// helper (`describe_conversation`) for the entries it has not read yet.
///
/// The helper's answer says which conversation it is (`run`), where its
/// entries start in the whole of it (`from`) and how many of its oldest went
/// past the most it keeps (`dropped`). Asked again, the reader gives the run
/// it read and where it stopped (`since`), and the helper answers the
/// entries from there on: a long conversation costs the window one more
/// entry, not the whole of it. «не слишком ли маленькое ограничение
/// в 1000?» (the owner, 2026-11-26). An older helper answers the whole
/// conversation and says none of it; then the reader keeps nothing.
///
/// A long conversation comes a page at a time, each saying whether more
/// follows (`more`), and one read asks for page after page until the last:
/// answered whole, a conversation of about 1200 entries went past the line
/// the window takes from the helper (1 MiB), the connection dropped and
/// History stood empty (2026-11-26).
///
/// The entries gone past the helper's most go from the reader too, but
/// many at once ([_letGo]): one at every entry more moved every entry's
/// place, and the pages built every one of them anew.
class ConversationReader {
  ConversationReader(this._ask, {this.most = 16});

  final Future<Map<String, Object?>> Function(Map<String, Object?> payload)
  _ask;

  /// How many conversations it keeps: the ones read last.
  final int most;

  final _kept = <String, _Kept>{};

  /// The conversation under [key], the whole of what the helper keeps;
  /// null when the helper could not say. What came before a page that
  /// failed is kept, and the next read goes on from there.
  Future<List<ConversationEntry>?> read(String key) async {
    while (true) {
      final page = await _page(key);
      if (page == null) return null;
      if (!page.more || page.read == 0) return page.whole;
    }
  }

  /// One answer of the helper read into what is kept: the whole kept now,
  /// how many entries the answer brought, and whether more follow.
  Future<({List<ConversationEntry> whole, int read, bool more})?> _page(
    String key,
  ) async {
    final before = _kept[key];
    final Map<String, Object?> answer;
    try {
      answer = await _ask({
        'key': key,
        if (before != null) ...{'since': before.end, 'run': before.run},
      });
    } on Object {
      return null;
    }
    final entries = conversationEntriesInPlace(answer);
    final (run, from, dropped) = (
      answer['run'],
      _whole(answer['from']),
      _whole(answer['dropped']),
    );
    if (run is! String || from == null || dropped == null) {
      _kept.remove(key);
      return (
        whole: List<ConversationEntry>.unmodifiable(entries.nonNulls),
        read: entries.length,
        more: false,
      );
    }
    // What is kept now: another read may have come back first.
    final kept = _kept.remove(key);
    var whole = entries;
    var start = from;
    if (kept != null &&
        kept.run == run &&
        from >= kept.from &&
        from <= kept.end) {
      whole = [...kept.entries.take(from - kept.from), ...entries];
      start = kept.from;
    }
    if (dropped - start >= _letGo(whole.length - (dropped - start))) {
      whole = whole.sublist(math.min(dropped - start, whole.length));
      start = dropped;
    }
    _kept[key] = _Kept(run, start, List.unmodifiable(whole));
    while (_kept.length > most) {
      _kept.remove(_kept.keys.first);
    }
    return (
      whole: List<ConversationEntry>.unmodifiable(whole.nonNulls),
      read: entries.length,
      more: answer['more'] == true,
    );
  }

  /// How many entries gone past the helper's most the reader keeps before
  /// it lets them go, of a conversation the helper keeps [kept] of.
  static int _letGo(int kept) => math.max(64, kept ~/ 4);

  static int? _whole(Object? value) => switch (value) {
    final int whole => whole,
    final double number when number == number.roundToDouble() => number.toInt(),
    _ => null,
  };
}

final class _Kept {
  const _Kept(this.run, this.from, this.entries);

  final String run;

  /// Where [entries] start in the whole conversation.
  final int from;

  /// Each in its place: null for one this build left out.
  final List<ConversationEntry?> entries;

  /// Where the reader stopped: the next entry's place.
  int get end => from + entries.length;
}
