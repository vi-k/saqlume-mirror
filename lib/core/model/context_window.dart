import 'package:flutter/foundation.dart';

import '../ipc/protocol_codec.dart';

/// How full a session's context is, as its Claude Code status line last
/// said it, or its codex thread's file (`context_window` on the row).
///
/// Of Claude Code, [usedPercentage] is of the window before the compaction,
/// as `/context` counts it, when Claude Code compacts on its own (2.1.336
/// and later): 100 is the compaction about to come. With auto-compact off,
/// or an older Claude Code, it is of the whole window ([ofTheCompaction]).
/// Of codex, it is codex's own «Context N% used», of the window it lets a
/// conversation fill less what it keeps for prompts and tools; its file
/// says nothing of the compaction, and [ofTheCompaction] is not read.
@immutable
final class ContextWindow {
  const ContextWindow({
    required this.usedPercentage,
    required this.totalInputTokens,
    required this.contextWindowSize,
  });

  /// Read from the row's `context_window`; null when it has none. Throws a
  /// [FormatException] when a number is missing or unreadable.
  static ContextWindow? fromJson(Object? json) => switch (json) {
    final Map<String, Object?> json => ContextWindow(
      usedPercentage: requiredDouble(json, 'used_percentage'),
      totalInputTokens: requiredInt(json, 'total_input_tokens'),
      contextWindowSize: requiredInt(json, 'context_window_size'),
    ),
    _ => null,
  };

  /// How much of the window before the compaction is used, 0 to 100.
  final double usedPercentage;

  /// The tokens in the context now.
  final int totalInputTokens;

  /// The model's whole window, in tokens.
  final int contextWindowSize;

  /// Whether the numbers show [usedPercentage] is of the window before the
  /// compaction. Claude Code rounds the tokens' share of that window; a
  /// share of the whole window is within half a point of the tokens over
  /// [contextWindowSize], and one of a smaller window is above it. Few
  /// tokens in a large window round the same either way: not shown then.
  bool get ofTheCompaction =>
      usedPercentage - totalInputTokens * 100 / contextWindowSize > 0.5;

  /// The window before the compaction, in tokens, as the numbers show it;
  /// null when the share is of the whole window, or the percent is under 10
  /// and tells the window too loosely.
  ///
  /// The percent is rounded, so the window lies between the tokens over the
  /// percent and a half more, and over it and a half less: a tenth either
  /// way at 10%. Of the counts in there the roundest is said, the nearest to
  /// the tokens over the percent among them: a window is set in round
  /// numbers (`autoCompactWindow`, 300000), and 98K at 10% is 1M, not 984K.
  int? get compactionWindow {
    if (!ofTheCompaction || usedPercentage < 10) return null;
    final tokens = totalInputTokens * 100;
    final low = tokens / (usedPercentage + 0.5);
    final high = tokens / (usedPercentage - 0.5);
    final guess = tokens / usedPercentage;
    var step = 1;
    while (step * 10 <= high) {
      step *= 10;
    }
    for (; step > 1; step ~/= 10) {
      final first = (low / step).ceil();
      final last = (high / step).floor();
      if (first <= last) {
        return (guess / step).round().clamp(first, last) * step;
      }
    }
    return guess.round();
  }

  @override
  bool operator ==(Object other) =>
      other is ContextWindow &&
      other.usedPercentage == usedPercentage &&
      other.totalInputTokens == totalInputTokens &&
      other.contextWindowSize == contextWindowSize;

  @override
  int get hashCode =>
      Object.hash(usedPercentage, totalInputTokens, contextWindowSize);
}
