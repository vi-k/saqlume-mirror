import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../app/formatting.dart';
import '../l10n/app_localizations.dart';
import '../panel/blocks/agent_marks.dart';
import 'tracker_bar.dart';
import 'tracker_review_run.dart';

// What the owner sees of the review the app runs of a task (task 390): a
// bar under its stages in its tab, of the tracker bar's buttons as a
// periodic task's, and a short line in its rows. «Что видит владелец» of
// `docs/records/2026-12-17-app-runs-review-design.md`; the bar as its mock
// was accepted with the design.

/// [agent]'s vendor in every word on a review: as the workflow's line of who
/// reviews writes it, `reviewer: codex gpt-6.3-astra high`, not as the rest
/// of the window names it (the owner's word 2026-12-17, question 5 of task
/// 390).
String _vendor(TrackerReviewAgent agent) => agent.vendor.name;

/// [agent] as the bar names it: its vendor, model and effort.
String trackerReviewAgentWords(
  AppLocalizations words,
  TrackerReviewAgent agent,
) {
  final model = [?agent.model, ?agent.effort].join(' ');
  final vendor = _vendor(agent);
  return model.isEmpty ? vendor : words.trackerReviewRunAgent(vendor, model);
}

/// What [out] says: the vendor and why it is out of the step.
String trackerReviewOutWords(AppLocalizations words, TrackerReviewOut out) =>
    words.trackerReviewRunOut(_vendor(out.agent), switch (out.why) {
      TrackerReviewOutWhy.notInstalled => 'not_installed',
      TrackerReviewOutWhy.limit => 'limit',
      TrackerReviewOutWhy.login => 'login',
      TrackerReviewOutWhy.silent => 'silent',
      TrackerReviewOutWhy.crashed => 'crashed',
      TrackerReviewOutWhy.badReport => 'bad_report',
    });

/// The vendors out of the step, each once, as the banner says them.
String trackerReviewOutsWords(AppLocalizations words, TrackerReviewRun run) =>
    {for (final out in run.out) trackerReviewOutWords(words, out)}.join(', ');

/// The short line a row of the task says of its review under its stages,
/// and whether it calls the owner; none with nothing to say: none going,
/// or its result written.
({String text, bool calling})? trackerReviewRowLine(
  AppLocalizations words,
  TrackerReviewRun? run,
) {
  if (run == null) return null;
  return switch (run.phase) {
    TrackerReviewPhase.reviewer || TrackerReviewPhase.judge => (
      text: switch (run.agent) {
        final agent? => words.trackerReviewRowGoes(_vendor(agent)),
        null => words.trackerReviewRowGoing,
      },
      calling: false,
    ),
    TrackerReviewPhase.waiting => switch (run.until) {
      final until? => (
        text: words.trackerReviewRowWaits(formatClockTime(words, until)),
        calling: false,
      ),
      null => (text: words.trackerReviewRowNobody, calling: true),
    },
    TrackerReviewPhase.stopped => (
      text: words.trackerReviewRowStopped,
      calling: false,
    ),
    TrackerReviewPhase.judged =>
      run.undelivered
          ? (text: words.trackerReviewRowUnheard, calling: true)
          : null,
  };
}

/// The bar of the review the app runs of a task, under its stages: going,
/// the role, who, how long, «Log» and «Stop»; waiting for a limit, till
/// when, who is out, «Try now»; with nobody left, in the colour that calls
/// the owner, who is out, «Log» and «Try again»; stopped, when, «Log» and
/// «Start again». Nothing once its result is written. A press with no
/// callback is not offered: the owner's own presses only.
class TrackerReviewBar extends StatefulWidget {
  const TrackerReviewBar({
    super.key,
    required this.run,
    required this.look,
    this.onLog,
    this.onStop,
    this.onAgain,
  });

  final TrackerReviewRun run;
  final TrackerBarLook look;
  final VoidCallback? onLog;
  final VoidCallback? onStop;
  final VoidCallback? onAgain;

  /// Whether [run] draws a bar at all.
  static bool shows(TrackerReviewRun? run) =>
      run != null && run.phase != TrackerReviewPhase.judged;

  @override
  State<TrackerReviewBar> createState() => _TrackerReviewBarState();
}

class _TrackerReviewBarState extends State<TrackerReviewBar> {
  /// Moves the time a program has gone while one goes.
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _keepTime();
  }

  @override
  void didUpdateWidget(TrackerReviewBar old) {
    super.didUpdateWidget(old);
    _keepTime();
  }

  void _keepTime() {
    if (!widget.run.goes) {
      _tick?.cancel();
      _tick = null;
    } else {
      _tick ??= Timer.periodic(
        const Duration(seconds: 30),
        (_) => setState(() {}),
      );
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final look = widget.look;
    final run = widget.run;
    final calling = run.stuck;
    final callingColour = theme.colorScheme.error;
    Widget sign(AgentSign sign, [Color? colour]) => Padding(
      padding: const EdgeInsets.only(right: 4),
      child: AgentMark(sign, size: 11, color: colour ?? look.quiet),
    );
    final (AgentSign mark, String head) = switch (run.phase) {
      TrackerReviewPhase.reviewer => (
        AgentSign.robot,
        words.trackerReviewRunReviewer,
      ),
      TrackerReviewPhase.judge => (
        AgentSign.robot,
        words.trackerReviewRunJudge,
      ),
      TrackerReviewPhase.waiting => switch (run.until) {
        final until? => (
          AgentSign.clock,
          words.trackerReviewRunWaitsLimit(formatClockTime(words, until)),
        ),
        null => (AgentSign.cross, words.trackerReviewRunNobody),
      },
      TrackerReviewPhase.stopped || TrackerReviewPhase.judged => (
        AgentSign.stop,
        words.trackerReviewRunStopped,
      ),
    };
    final said = <String>[
      if (run.goes) ...[
        if (run.agent case final agent?) trackerReviewAgentWords(words, agent),
        formatDuration(words, clock.now().difference(run.since)),
        if (run.phase == TrackerReviewPhase.judge && run.found != null)
          words.trackerReviewRunFound(run.found!),
      ] else if (run.phase == TrackerReviewPhase.waiting)
        for (final out in {
          for (final out in run.out) trackerReviewOutWords(words, out),
        })
          out
      else if (run.phase == TrackerReviewPhase.stopped)
        words.trackerReviewRunAt(formatClockTime(words, run.since)),
    ];
    final again = run.phase == TrackerReviewPhase.waiting
        ? (calling
              ? words.trackerReviewRunAgain
              : words.trackerReviewRunAgainNow)
        : words.trackerReviewRunStartAgain;
    final acts = <(Key, AgentSign, String, String, VoidCallback)>[
      if (widget.onLog case final log?)
        (
          const ValueKey('tracker-review-log'),
          AgentSign.code,
          words.trackerReviewRunLog,
          words.trackerReviewRunLogTip,
          log,
        ),
      if (widget.onStop case final stop? when run.goes)
        (
          const ValueKey('tracker-review-stop'),
          AgentSign.stop,
          words.trackerReviewRunStop,
          words.trackerReviewRunStopTip,
          stop,
        )
      else if (widget.onAgain case final onAgain? when !run.goes)
        (
          const ValueKey('tracker-review-again'),
          run.phase == TrackerReviewPhase.stopped
              ? AgentSign.play
              : AgentSign.repeat,
          again,
          again,
          onAgain,
        ),
    ];
    return TrackerBarWrap(
      key: const ValueKey('tracker-review-bar'),
      children: [
        TrackerBarButton(
          key: const ValueKey('tracker-review-head'),
          tip: head,
          children: [
            sign(mark, calling ? callingColour : null),
            Text(
              head,
              style: look.value.copyWith(
                fontWeight: FontWeight.w600,
                color: calling ? callingColour : null,
              ),
            ),
          ],
        ),
        for (final text in said) ...[
          trackerBarSeparator(look.quiet),
          TrackerBarButton(
            tip: text,
            children: [Text(text, style: look.value)],
          ),
        ],
        // The owner's presses, apart from what is said.
        if (acts.isNotEmpty) trackerBarSeparator(look.quiet),
        for (final (key, mark, text, tip, onTap) in acts)
          TrackerBarButton(
            key: key,
            tip: tip,
            onTap: onTap,
            children: [
              sign(mark),
              Text(text, style: look.value),
            ],
          ),
      ],
    );
  }
}
