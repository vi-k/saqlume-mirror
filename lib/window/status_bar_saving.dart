import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart';
import '../core/model/window_values.dart';
import '../l10n/app_localizations.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/hover_card.dart' show HoverCardSurface, cardQuietColour;
import '../shared/sign_beside.dart';
import '../tracker/tracker_push.dart';
import '../tracker/tracker_saving.dart';
import '../tracker/tracker_saving_note.dart';
import 'status_bar.dart' show WindowStatusBar, statusBarQuiet;
import 'status_bar_limits.dart' show StatusBarCard;

/// The item of the status bar that saves the tracker of the centre's project
/// to its repository: the owner's choice of 2026-12-15, «А, напоминать через
/// сутки» (task 88, `docs/records/2026-12-15-tracker-saving-design.md`).
///
/// It stands almost always, so it is quiet: a tick and the time when all is
/// saved, the tray and the time in grey when something is new. Amber when
/// nothing was ever saved or something new has waited for over a day, red
/// with a short reason when the last press failed. A ring and the percent
/// while a save goes; the date in place of the time for a save not of
/// today. A press saves; a pointer resting on it opens a card
/// ([StatusBarCard]) with the whole sentence and git's own words.
final class StatusBarSaving extends StatelessWidget {
  const StatusBarSaving({super.key, required this.view, required this.onPress});

  final TrackerSavingView view;
  final VoidCallback onPress;

  /// The room between the sign and the words.
  static const _gap = 3.0;

  /// What the item says, its sign and its colour.
  static ({String text, _Sign sign, Color colour}) look(
    BuildContext context,
    TrackerSavingView view,
  ) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final quiet = statusBarQuiet(theme);
    final amber = trackerSavingAmber(theme);
    final red = theme.colorScheme.error;
    final now = clock.now();
    final at = switch (view.savedAt) {
      final saved? =>
        _sameDay(saved, now)
            ? formatClockTime(words, saved)
            : formatDayWithYear(words, saved, now: now),
      null => '',
    };
    if (view.percent case final percent?) {
      return (text: '$percent%', sign: _Sign.ring, colour: quiet);
    }
    if (view.failure?.failure case final failure?) {
      return (
        text: switch (failure) {
          TrackerPushFailure.rejected => words.trackerSavingForeign,
          TrackerPushFailure.refused => words.trackerSavingRefused,
          TrackerPushFailure.offline => words.trackerSavingOffline,
          TrackerPushFailure.login => words.trackerSavingLogin,
          TrackerPushFailure.missing => words.trackerSavingMissing,
          TrackerPushFailure.silent => words.trackerSavingSilent,
          TrackerPushFailure.other => words.trackerSavingOther,
        },
        sign: _Sign.upload,
        colour: red,
      );
    }
    return switch (view.shape) {
      TrackerSavedShape.saved => (text: at, sign: _Sign.tick, colour: quiet),
      TrackerSavedShape.fresh => (text: at, sign: _Sign.upload, colour: quiet),
      TrackerSavedShape.stale => (text: at, sign: _Sign.upload, colour: amber),
      TrackerSavedShape.never => (
        text: words.trackerSavingNever,
        sign: _Sign.upload,
        colour: amber,
      ),
      TrackerSavedShape.foreign => (
        text: words.trackerSavingForeign,
        sign: _Sign.upload,
        colour: red,
      ),
    };
  }

  /// How wide the item stands in [context]: the bar keeps its room before
  /// the limits take theirs, so that a narrow window does not drop it with
  /// them.
  static double widthOf(BuildContext context, TrackerSavingView view) {
    final said = look(context, view);
    final painter = TextPainter(
      // The style a [Text] paints in: the context's own, with the item's
      // size and colour over it.
      text: TextSpan(
        text: said.text,
        style: DefaultTextStyle.of(context).style.merge(_style(said.colour)),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = WindowStatusBar.signSize + _gap + painter.width;
    painter.dispose();
    return width;
  }

  static TextStyle _style(Color colour) =>
      TextStyle(fontSize: WindowStatusBar.textSize, color: colour);

  @override
  Widget build(BuildContext context) {
    final said = look(context, view);
    final style = _style(said.colour);
    const size = WindowStatusBar.signSize;
    final row = Row(
      key: const ValueKey('status-bar-tracker-saving'),
      mainAxisSize: MainAxisSize.min,
      children: [
        SignBeside(
          style: style,
          child: switch (said.sign) {
            _Sign.ring => SizedBox.square(
              key: const ValueKey('status-bar-tracker-saving-ring'),
              dimension: size,
              child: Padding(
                padding: const EdgeInsets.all(1.5),
                child: CircularProgressIndicator(
                  value: (view.percent ?? 0) / 100,
                  strokeWidth: 1.4,
                  color: said.colour,
                  backgroundColor: said.colour.withValues(alpha: 0.3),
                ),
              ),
            ),
            _Sign.tick => AgentMark(
              AgentSign.tick,
              key: const ValueKey('status-bar-tracker-saving-tick'),
              size: size,
              color: said.colour,
            ),
            _Sign.upload => AgentMark(
              AgentSign.upload,
              key: const ValueKey('status-bar-tracker-saving-upload'),
              size: size,
              color: said.colour,
            ),
          },
        ),
        if (said.text.isNotEmpty) ...[
          const SizedBox(width: _gap),
          Text(said.text, style: style, maxLines: 1, softWrap: false),
        ],
      ],
    );
    final card = _sentences(context, view);
    return Semantics(
      tooltip: card.join('\n'),
      child: StatusBarCard(
        cardKey: const ValueKey('status-bar-tracker-saving-card'),
        card: (context) => _SavingFacts(card),
        child: InkWell(
          key: const ValueKey('status-bar-tracker-saving-press'),
          borderRadius: BorderRadius.circular(4),
          // A press while a save goes does nothing: the ring says so.
          onTap: view.pushing
              ? null
              : acted(
                  const Act(
                    OwnerAction.trackerPress,
                    place: ActOf.statusBar,
                    what: ActOf.saveTracker,
                  ),
                  onPress,
                ),
          child: row,
        ),
      ),
    );
  }

  /// What the card says, line by line: the whole sentence, git's words when
  /// a press failed, and what a press does.
  static List<String> _sentences(BuildContext context, TrackerSavingView view) {
    final words = AppLocalizations.of(context)!;
    final now = clock.now();
    final at = switch (view.savedAt) {
      final saved? => formatTimeNearWithYear(words, saved, now: now),
      null => '',
    };
    final failure = view.failure;
    return [
      if (view.percent case final percent?)
        words.trackerSavingCardPushing('$percent%')
      else if (failure?.failure case final kind?) ...[
        switch (kind) {
          TrackerPushFailure.rejected => words.trackerSavingCardForeign,
          TrackerPushFailure.refused => words.trackerSavingCardRefused,
          TrackerPushFailure.offline => words.trackerSavingCardOffline,
          TrackerPushFailure.login => words.trackerSavingCardLogin,
          TrackerPushFailure.missing => words.trackerSavingCardMissing,
          TrackerPushFailure.silent => words.trackerSavingCardSilent,
          TrackerPushFailure.other => words.trackerSavingCardOther,
        },
        if (failure!.words.isNotEmpty) _lastLines(failure.words),
      ] else
        switch (view.shape) {
          TrackerSavedShape.saved => words.trackerSavingCardSaved(at),
          TrackerSavedShape.fresh => words.trackerSavingCardFresh(at),
          TrackerSavedShape.stale => words.trackerSavingCardStale(
            formatDuration(
              words,
              WindowValues.of(context).time(WindowNumber.unsavedAfter),
            ),
            at,
          ),
          TrackerSavedShape.never => words.trackerSavingCardNever,
          TrackerSavedShape.foreign => words.trackerSavingCardForeign,
        },
      if (!view.pushing) words.trackerSavingCardPress,
    ];
  }

  /// The last lines git said, as many as a card holds.
  static String _lastLines(String words) {
    final lines = words.split('\n');
    return lines.length <= 8
        ? words
        : lines.sublist(lines.length - 8).join('\n');
  }

  static bool _sameDay(DateTime a, DateTime b) {
    final x = a.toLocal();
    final y = b.toLocal();
    return x.year == y.year && x.month == y.month && x.day == y.day;
  }
}

/// The amber of a reminder on the status bar, as the owner accepted it in
/// the design's mock (task 88): lighter in the dark theme, darker in the
/// light one, so that it reads on either.
Color trackerSavingAmber(ThemeData theme) => theme.brightness == Brightness.dark
    ? const Color(0xFFE0A040)
    : const Color(0xFFB06A00);

enum _Sign { ring, tick, upload }

/// The card's lines: the sentence first, git's words and the press quiet.
final class _SavingFacts extends StatelessWidget {
  const _SavingFacts(this.lines);

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = theme.textTheme.bodySmall;
    final quiet = body?.copyWith(color: cardQuietColour(theme));
    return HoverCardSurface(
      children: [
        for (final (index, line) in lines.indexed)
          Text(line, style: index == 0 ? body : quiet),
      ],
    );
  }
}
