import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../app/formatting.dart';
import '../console/console_palette.dart' show consoleTextStyle;
import '../core/model/helper_numbers.dart';
import '../core/model/load_pause.dart';
import '../core/model/routine_event.dart';
import '../core/model/routine_task.dart';
import '../l10n/app_localizations.dart';
import '../launch/launch_login.dart';
import '../panel/block_menu.dart' show panelMenuItemStyle, panelMenuStyle;
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/section_colours.dart' show SectionHue, sectionHueColour;
import '../shared/app_buttons.dart' show PlainPress;
import '../shared/window_measure.dart';
import 'routine_rule_choice.dart';
import 'tracker_bar.dart';
import 'tracker_edits.dart' show trackerLineDiff;
import 'tracker_model.dart' show RoutineFormText, RoutineSettingsDraft;
import 'tracker_page.dart' show TrackerRequestLine, TrackerRequestLineFate;
import 'tracker_routine_words.dart';
import 'tracker_row_parts.dart' show trackerRoutineSign;

// A periodic task's tab (task 84): the bar of its plate — its rule, who
// runs it, its limit and next time, the owner's buttons — the runs over
// its feed, and the dialogs of its settings and of its next run once. See
// «Окно» of `docs/records/2026-12-13-periodic-tasks-design.md`.

/// The name of a periodic task's agent as the window says it.
String routineAgentName(String? agent) => switch (agent) {
  'claude' => 'Claude Code',
  'codex' => 'Codex',
  null || '' => '?',
  final other => other,
};

/// What runs [routine], in a line: its command, its agent and model, or
/// both.
String routineRunnerLine(TrackerRoutine routine) {
  final agent = [routineAgentName(routine.agent), ?routine.model].join(' · ');
  final command = routine.command ?? '?';
  return switch (routine.runner) {
    RoutineRunner.command => command,
    RoutineRunner.agent => agent,
    RoutineRunner.commandThenAgent => '$command → $agent',
  };
}

/// The limit of a routine that names none.
Duration routineLimitByDefault(BuildContext context) => Duration(
  minutes: HelperNumbers.of(context, HelperNumber.routineLimitMinutes),
);

/// The bar along the bottom of a periodic task's plate: its rule, who runs
/// it, its limit and, while it is open, its next time, each a sign and its
/// value; then the owner's buttons. A callback left null leaves its
/// property only shown and its button out: an archived task's tab, or one
/// the window does not change, shows the properties alone.
class TrackerRoutineBar extends StatelessWidget {
  const TrackerRoutineBar({
    super.key,
    required this.routine,
    required this.look,
    this.commandChanged = false,
    this.runNote,
    this.onPauseRun,
    this.onGoOnRun,
    this.onSettings,
    this.onNextOnce,
    this.onOnceAt,
    this.onRunNow,
    this.onPause,
    this.onResume,
    this.onAllow,
    this.onClose,
  });

  final TrackerRoutine routine;
  final TrackerBarLook look;

  /// Its command was edited past the window: Allow stands at its buttons.
  final bool commandChanged;

  /// Why its run stands, or that it goes lowered (`periodicRunNote`).
  final String? runNote;

  /// Pauses its run, or lets it go on (task 152); [onPause] and [onResume]
  /// are its schedule's.
  final VoidCallback? onPauseRun;
  final VoidCallback? onGoOnRun;

  /// A press on the rule, the runner or the limit: the settings' dialog.
  final VoidCallback? onSettings;

  /// A press on the next time: the dialog of the next run once.
  final VoidCallback? onNextOnce;

  /// New time of a routine of one run (task 393): the dialog of its moment.
  final VoidCallback? onOnceAt;
  final VoidCallback? onRunNow;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onAllow;

  /// Closed as done or dropped, from the menu of Close.
  final ValueChanged<RoutineStatus>? onClose;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final now = clock.now();
    final p = routine;
    String tip(String what) =>
        onSettings == null ? what : words.trackerRoutineBarEdit(what);
    Widget value(String text) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 280),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: look.value,
      ),
    );
    Widget sign(AgentSign sign, {Color? colour}) => Padding(
      padding: const EdgeInsets.only(right: 4),
      child: AgentMark(sign, size: 11, color: colour ?? look.quiet),
    );

    final ruleWords = routineRuleWords(words, p.rule);
    final ruleSaid = words.trackerRoutineBarRule(
      p.kind == RoutineKind.manual ? ruleWords : p.rule ?? ruleWords,
    );
    final zone = p.zone;
    final timed = (p.rule ?? '').trim();
    final ruleTip =
        zone != null && (timed.startsWith('at ') || timed.startsWith('once '))
        ? words.trackerRoutineBarZone(ruleSaid, zone)
        : ruleSaid;
    final login = p.login;
    final runnerTip = [
      words.trackerRoutineBarRunner(p.runner.wire),
      routineRunnerLine(p),
      if (login != null && p.runner.hasAgent)
        words.trackerRoutineBarLogin(
          login == routineSharedLogin ? words.loginShared : login,
        ),
    ].join(': ');
    final limit = formatDuration(
      words,
      p.limit > 0 ? Duration(seconds: p.limit) : routineLimitByDefault(context),
    );
    final next = p.next;
    final reason = p.nextReason;
    final properties = <Widget>[
      TrackerBarButton(
        key: const ValueKey('tracker-periodic-rule'),
        tip: tip(ruleTip),
        quiet: look.quiet,
        onTap: onSettings,
        // The rule's own kind (task 393): a sign saying otherwise than the
        // words beside it would mislead.
        children: [sign(trackerRoutineSign(p.kind)), value(ruleWords)],
      ),
      trackerBarSeparator(look.quiet),
      TrackerBarButton(
        key: const ValueKey('tracker-periodic-runner'),
        tip: tip(runnerTip),
        quiet: look.quiet,
        onTap: onSettings,
        children: [
          sign(p.runner.hasAgent ? AgentSign.robot : AgentSign.shell),
          value(routineRunnerLine(p)),
        ],
      ),
      trackerBarSeparator(look.quiet),
      // A run in a terminal has no limit: where it goes stands in its place
      // (task 522).
      if (p.inTerminal)
        TrackerBarButton(
          key: const ValueKey('tracker-periodic-place'),
          tip: tip(words.trackerRoutinePlace(p.place.name)),
          quiet: look.quiet,
          onTap: onSettings,
          children: [value(words.trackerRoutineInTerminal)],
        )
      else
        TrackerBarButton(
          key: const ValueKey('tracker-periodic-limit'),
          tip: tip(words.trackerRoutineBarLimit(limit)),
          quiet: look.quiet,
          onTap: onSettings,
          children: [sign(AgentSign.stop), value(limit)],
        ),
      // The condition over the rule (task 152).
      if (p.whenAway) ...[
        trackerBarSeparator(look.quiet),
        TrackerBarButton(
          key: const ValueKey('tracker-periodic-away'),
          tip: tip(routineOnlyAwayWords(words)),
          quiet: look.quiet,
          onTap: onSettings,
          children: [value(routineOnlyAwayWords(words))],
        ),
      ],
      if (runNote case final note?) ...[
        trackerBarSeparator(look.quiet),
        KeyedSubtree(
          key: const ValueKey('tracker-periodic-run-note'),
          child: value(note),
        ),
      ],
      if (p.status == RoutineStatus.open && next != null && !p.once) ...[
        trackerBarSeparator(look.quiet),
        TrackerBarButton(
          key: const ValueKey('tracker-periodic-next'),
          tip: reason == null
              ? words.trackerRoutineBarNext(
                  formatTimeNear(words, next, now: now),
                )
              : words.trackerRoutineBarNextWhy(
                  formatTimeNear(words, next, now: now),
                  reason,
                ),
          quiet: look.quiet,
          onTap: onNextOnce,
          children: [
            sign(AgentSign.clock),
            value(routineNextWords(words, next, now: now)),
          ],
        ),
      ],
    ];
    Widget action(
      String key,
      AgentSign mark,
      String said,
      VoidCallback onTap, {
      String? tip,
      Color? colour,
    }) => TrackerBarButton(
      key: ValueKey(key),
      tip: tip ?? said,
      quiet: look.quiet,
      onTap: onTap,
      children: [
        sign(mark, colour: colour),
        Text(said, style: look.value.copyWith(color: colour)),
      ],
    );
    final close = onClose;
    final actions = <Widget>[
      if (onAllow case final allow? when commandChanged)
        action(
          'tracker-periodic-allow',
          AgentSign.tickRing,
          words.trackerRoutineAllow,
          allow,
          tip: words.trackerRoutineAllowTip(p.command ?? '?'),
          colour: theme.colorScheme.error,
        ),
      if (onOnceAt case final at?)
        action(
          'tracker-periodic-once-at',
          AgentSign.clock,
          words.trackerRoutineOnceAt,
          at,
        ),
      if (onRunNow case final run?)
        action(
          'tracker-periodic-run-now',
          AgentSign.play,
          words.trackerRoutineRunNow,
          run,
        ),
      if (onPauseRun case final pause?)
        action(
          'tracker-periodic-pause-run',
          AgentSign.pause,
          words.trackerRoutinePauseRun,
          pause,
          tip: words.rowActionPauseRun,
        ),
      if (onGoOnRun case final goOn?)
        action(
          'tracker-periodic-go-on',
          AgentSign.play,
          words.trackerRoutineGoOn,
          goOn,
          tip: words.rowActionGoOnRun,
        ),
      if (onPause case final pause?)
        action(
          'tracker-periodic-pause',
          AgentSign.pauseRing,
          words.trackerRoutinePause,
          pause,
        ),
      if (onResume case final resume?)
        action(
          'tracker-periodic-resume',
          AgentSign.play,
          words.trackerRoutineResume,
          resume,
        ),
      if (close != null)
        MenuAnchor(
          style: panelMenuStyle(theme),
          menuChildren: WindowSized.all([
            for (final status in [RoutineStatus.done, RoutineStatus.dropped])
              MenuItemButton(
                key: ValueKey('tracker-periodic-close-${status.wire}'),
                style: panelMenuItemStyle(theme),
                onPressed: () => close(status),
                child: Text(words.trackerRoutineCloseAs(status.wire)),
              ),
          ]),
          builder: (context, menu, _) => TrackerBarButton(
            key: const ValueKey('tracker-periodic-close'),
            tip: words.trackerRoutineClose,
            menu: true,
            lit: menu.isOpen,
            quiet: look.quiet,
            onTap: () => menu.isOpen ? menu.close() : menu.open(),
            children: [
              sign(AgentSign.cross),
              Text(words.trackerRoutineClose, style: look.value),
            ],
          ),
        ),
    ];
    return TrackerBarWrap(
      key: const ValueKey('tracker-periodic-bar'),
      children: [
        ...properties,
        if (actions.isNotEmpty) ...[
          trackerBarSeparator(look.quiet),
          ...actions,
        ],
      ],
    );
  }
}

/// The runs of a periodic task over its feed, the newest first: when each
/// ended, how long it took, how it began, what came of it; its log, which
/// a press opens as a file's tab, or that the log is deleted; its
/// session's console while it lives. At most [_shownLines] lines high, the
/// rest scrolled.
class TrackerRoutineRuns extends StatelessWidget {
  const TrackerRoutineRuns({
    super.key,
    required this.runs,
    required this.count,
    required this.style,
    required this.quiet,
    this.going = false,
    this.stands = false,
    this.troubles = const [],
    this.kind = RoutineKind.periodic,
    this.onOpenLog,
    this.consoleOf,
  });

  /// As the helper gave them, the oldest first.
  final List<RoutineRunLine> runs;

  /// Whether a run goes on: with none ended, it is the first.
  final bool going;

  /// Whether that run stands (task 152).
  final bool stands;

  /// What keeps it from its runs, over them (`routineTroubles`).
  final List<({String text, bool bad})> troubles;

  /// What starts it: one of one run has its one run, not a first of many
  /// (task 393), and a quiet end of one run by hand is `done` (task 522).
  final RoutineKind kind;

  /// How many runs it has had, all told.
  final int count;
  final TextStyle style;
  final Color quiet;

  /// A run's log pressed, by its whole path.
  final ValueChanged<String>? onOpenLog;

  /// What shows a session's console, none when it does not live.
  final VoidCallback? Function(String session)? consoleOf;

  static const _shownLines = 6;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final now = clock.now();
    final once = kind == RoutineKind.once;
    final lineHeight = (style.fontSize ?? 12) * (style.height ?? 1.4) + 4;
    final quietStyle = style.copyWith(color: quiet);
    final link = style.copyWith(
      color: Theme.of(context).colorScheme.primary,
      decoration: TextDecoration.underline,
    );
    Widget row(RoutineRunLine run) {
      final took = run.outcome == RoutineOutcome.missed
          ? null
          : formatDuration(words, run.ended.difference(run.started));
      final by = words.trackerRoutineRunBy(run.by.name);
      final next = run.next;
      final reason = run.nextReason;
      final line = [
        formatTimeNear(words, run.ended, now: now),
        ?took,
        if (by.isNotEmpty) by,
        routineRunOutcomeWords(words, run, manual: kind == RoutineKind.manual),
        // A routine of one run, or by hand, takes no next its run asks for:
        // said as an ask, with no reason too (the review of task 393).
        if ((once || kind == RoutineKind.manual) && next != null)
          reason == null
              ? words.trackerRoutineRunAsked(
                  formatTimeNear(words, next, now: now),
                )
              : words.trackerRoutineRunAskedWhy(
                  formatTimeNear(words, next, now: now),
                  reason,
                )
        else if (next != null && reason != null)
          words.trackerRoutineRunNext(
            formatTimeNear(words, next, now: now),
            reason,
          ),
        ?routineRunEventsWords(words, run),
      ].join(' · ');
      final path = run.logPath;
      final open = onOpenLog;
      final session = run.session;
      final console = session == null ? null : consoleOf?.call(session);
      return PlainPress(
        key: ValueKey('tracker-periodic-run-${run.id}'),
        act: null,
        onPressed: path != null && open != null ? () => open(path) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: run.outcome == RoutineOutcome.failed
                      ? style.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        )
                      : style,
                ),
              ),
              if (path != null && open != null) ...[
                const SizedBox(width: 8),
                Text(
                  words.trackerRoutineRunLog,
                  key: ValueKey('tracker-periodic-run-log-${run.id}'),
                  style: link,
                ),
              ] else if (run.inTerminal) ...[
                const SizedBox(width: 8),
                Text(
                  words.trackerRoutineInTerminal,
                  key: ValueKey('tracker-periodic-run-terminal-${run.id}'),
                  style: quietStyle,
                ),
              ] else if (run.log != null) ...[
                const SizedBox(width: 8),
                Text(
                  words.trackerRoutineRunLogGone,
                  key: ValueKey('tracker-periodic-run-log-gone-${run.id}'),
                  style: quietStyle,
                ),
              ],
              if (console != null) ...[
                const SizedBox(width: 8),
                PlainPress(
                  key: ValueKey('tracker-periodic-run-console-${run.id}'),
                  act: null,
                  onPressed: console,
                  child: Text(words.trackerRoutineRunConsole, style: link),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final newest = runs.reversed.toList();
    return Column(
      key: const ValueKey('tracker-periodic-runs'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, trouble) in troubles.indexed)
          Text(
            trouble.text,
            key: ValueKey('tracker-periodic-trouble-$index'),
            style: trouble.bad
                ? style.copyWith(color: Theme.of(context).colorScheme.error)
                : quietStyle,
          ),
        Text(
          words.trackerRoutineRuns(count),
          style: quietStyle.copyWith(fontWeight: FontWeight.w600),
        ),
        if (newest.isEmpty)
          Text(switch ((once, going, stands)) {
            (true, false, _) => words.trackerRoutineOnceNotYet,
            (true, true, true) => words.trackerRoutineOnceRunPaused,
            (true, true, false) => words.trackerRoutineOnceRunning,
            (false, false, _) => words.trackerRoutineNoRuns,
            (false, true, true) => words.trackerRoutineFirstRunPaused,
            (false, true, false) => words.trackerRoutineFirstRun,
          }, style: quietStyle)
        else
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: lineHeight * _shownLines),
            child: ListView(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              children: [for (final run in newest) row(run)],
            ),
          ),
      ],
    );
  }
}

/// The fields of a periodic task's settings, for its settings' dialog and
/// for a new one's tab: its rule in its parts, who runs it, its command,
/// its agent with its login and model, its limit, each chosen rather than
/// typed where it can be.
final class RoutineSettingsForm extends ChangeNotifier {
  RoutineSettingsForm({TrackerRoutine? from, this.made})
    : runner = from?.runner ?? RoutineRunner.command,
      agent = from?.agent ?? 'claude',
      zone = from?.zone,
      rule = TextEditingController(
        text:
            from?.rule ??
            switch (made) {
              final made? => _freshRule(made),
              null => RoutineRuleChoice.fresh.rule,
            },
      ),
      command = TextEditingController(text: from?.command ?? ''),
      login = from?.login,
      model = TextEditingController(text: from?.model ?? ''),
      limit = from == null || from.limit <= 0 ? null : from.limit ~/ 60,
      away = from?.whenAway ?? false,
      onReturn = from?.onReturn,
      place = from != null && from.inTerminal
          ? from.place
          : RoutinePlace.background,
      _hadAway = from?.whenAway ?? false,
      _hadReturn = from?.onReturn,
      _hadRule = from?.rule {
    _choice = RoutineRuleChoice.parse(rule.text);
    _count.text = '${_choice?.count ?? 30}';
  }

  /// The fields as a new routine's draft keeps them. Its rule says which
  /// [made] it is, not the tab: a build whose form chose any rule kept them
  /// all under one path.
  RoutineSettingsForm.ofText(RoutineFormText text)
    : made = RoutineKind.of(text.rule),
      runner = text.runner,
      agent = text.agent,
      zone = null,
      rule = TextEditingController(text: text.rule),
      command = TextEditingController(text: text.command),
      login = text.login.trim().isEmpty ? null : text.login.trim(),
      model = TextEditingController(text: text.model),
      limit = int.tryParse(text.limit.trim()),
      away = text.away,
      onReturn = text.onReturn,
      place = text.place,
      _hadRule = null {
    _choice = RoutineRuleChoice.parse(rule.text);
    _count.text = '${_choice?.count ?? 30}';
  }

  static String _freshRule(RoutineKind made) => switch (made) {
    RoutineKind.manual => routineManualRule,
    RoutineKind.once => RoutineRuleChoice.onceAfter(clock.now()).rule,
    RoutineKind.event => _freshEvent.rule,
    RoutineKind.periodic => RoutineRuleChoice.fresh.rule,
  };

  static const _freshEvent = RoutineRuleChoice(
    kind: RoutineRuleKind.event,
    events: [
      RoutineEventChoice('low_disk_space', {RoutineMoment.began}),
    ],
  );

  /// What starts a new routine, by the block it is made in: its form offers
  /// the rules of that alone (task 522). None for one already made, whose
  /// rule may become any.
  final RoutineKind? made;

  /// The kinds of rule the form offers.
  List<RoutineRuleKind> get kinds => [
    for (final kind in RoutineRuleKind.values)
      if (made == null || kind.starts == made) kind,
  ];

  /// What starts the routine as chosen: its sign.
  RoutineKind get kind => RoutineKind.of(rule.text);

  RoutineRunner runner;
  String agent;

  /// Where its command goes (task 522), asked while [asksPlace].
  RoutinePlace place;

  /// A terminal was chosen, and then a rule or a runner that has none: the
  /// form says the command goes in the background again.
  bool get placeLost => _placeLost;
  bool _placeLost = false;

  /// Whether the place is asked: of a command run by hand.
  bool get asksPlace =>
      _choice?.kind == RoutineRuleKind.manual &&
      runner == RoutineRunner.command;

  void setPlace(RoutinePlace value) {
    place = value;
    notifyListeners();
  }

  void _settlePlace() {
    if (asksPlace) {
      _placeLost = false;
    } else if (place.inTerminal) {
      place = RoutinePlace.background;
      _placeLost = true;
    }
  }

  /// The fields as chosen, for a new periodic task's draft.
  RoutineFormText get text => (
    runner: runner,
    agent: agent,
    rule: rule.text,
    command: command.text,
    login: login ?? '',
    model: model.text,
    limit: limit == null ? '' : '$limit',
    away: away,
    onReturn: onReturn,
    place: place,
  );

  /// Told when a choice or a field changes.
  Listenable get changes => Listenable.merge([this, command, model]);

  /// The zone its header had: kept for a rule by a time of day, which the
  /// helper reads in the Mac's zone when none is said.
  final String? zone;

  /// The rule as its header writes it, kept as [choice] makes it.
  final TextEditingController rule;
  final TextEditingController command;

  /// The login's folder, [routineSharedLogin] for the shared login, none
  /// for the one a new session in the project is offered first.
  String? login;
  final TextEditingController model;

  /// The limit in minutes, none for the default.
  int? limit;

  /// It runs only while the owner is away from the Mac (task 152).
  bool away = false;

  /// Whether the header had the condition: only then does an unticked box
  /// say to take it away.
  bool _hadAway = false;

  /// What its run does once the owner is back, none as the settings say
  /// (task 152).
  AwayReturn? onReturn;

  /// The way its header had: only a change of it is said.
  AwayReturn? _hadReturn;

  /// The rule its header had: a moment of one run that passed is kept as
  /// it is while other settings change (task 393).
  final String? _hadRule;

  void setOnReturn(AwayReturn? value) {
    onReturn = value;
    notifyListeners();
  }

  /// Whether the way of a return is asked: for a command that runs while
  /// the owner is away; a session's run goes on whatever it says.
  bool get asksReturn => asksAway && away && runner.hasCommand;

  /// Whether the condition is asked: one run by hand waits for no absence.
  bool get asksAway => _choice?.kind != RoutineRuleKind.manual;

  void setAway(bool value) {
    away = value;
    notifyListeners();
  }

  /// The rule in its parts; none for a rule written by hand the form cannot
  /// show, kept as it is until another is chosen.
  RoutineRuleChoice? get choice => _choice;
  RoutineRuleChoice? _choice;

  /// The interval's count as typed.
  TextEditingController get count => _count;
  final _count = TextEditingController();

  void setChoice(RoutineRuleChoice value) {
    _choice = value;
    rule.text = value.rule;
    _settlePlace();
    notifyListeners();
  }

  /// The rule changed by [change], from the rule as it stands now rather
  /// than as the fields last drew it: a press can come before they redraw.
  void changeChoice(
    RoutineRuleChoice Function(RoutineRuleChoice choice) change,
  ) => setChoice(change(_choice ?? RoutineRuleChoice.fresh));

  /// The interval's count typed: the rule follows it.
  void countTyped(String typed) {
    final value = int.tryParse(typed.trim()) ?? 0;
    final choice = _choice ?? RoutineRuleChoice.fresh;
    setChoice(choice.copyWith(kind: RoutineRuleKind.every, count: value));
  }

  void setRunner(RoutineRunner value) {
    runner = value;
    _settlePlace();
    notifyListeners();
  }

  void setAgent(String value) {
    agent = value;
    notifyListeners();
  }

  void setLogin(String? value) {
    login = value;
    notifyListeners();
  }

  void setModel(String value) {
    model.text = value;
    notifyListeners();
  }

  void setLimit(int? minutes) {
    limit = minutes;
    notifyListeners();
  }

  /// Why the settings cannot go as chosen: an interval of none, a time of
  /// day on no day, an event at no moment of it, a moment of one run chosen in
  /// the past; none when they can.
  String? problem(AppLocalizations words) {
    final choice = _choice;
    if (choice == null) return null;
    if (choice.kind == RoutineRuleKind.once) {
      final kept = rule.text.trim() == _hadRule?.trim();
      return kept || choice.moment.isAfter(clock.now())
          ? null
          : words.trackerRoutineOncePast;
    }
    if (choice.complete) return null;
    return switch (choice.kind) {
      RoutineRuleKind.at => words.trackerRoutineNoDays,
      RoutineRuleKind.event => words.trackerRoutineNoMoments,
      _ => words.trackerRoutineNoCount,
    };
  }

  /// The kind of rule [kind] chosen: one of one run starts at the first
  /// whole hour an hour on, Days of the week over all seven days, Every
  /// day's, on Monday to Friday, the others keep what they share.
  void chooseKind(RoutineRuleKind kind) => changeChoice((now) {
    final chosen = kind == RoutineRuleKind.once && now.kind != kind
        ? RoutineRuleChoice.onceAfter(clock.now(), from: now)
        : kind == RoutineRuleKind.event && now.events.isEmpty
        ? now.copyWith(kind: kind, events: _freshEvent.events)
        : now.copyWith(kind: kind);
    return kind == RoutineRuleKind.at &&
            now.kind != kind &&
            chosen.days.length == routineWeekdays.length
        ? chosen.copyWith(days: routineWorkdays)
        : chosen;
  });

  /// The settings as chosen; the helper judges the rule and the command.
  RoutineSettingsDraft draft() {
    String? text(TextEditingController field) {
      final typed = field.text.trim();
      return typed.isEmpty ? null : typed;
    }

    final rule = text(this.rule);
    // A moment of one run chosen anew is the Mac's, as the form judged it
    // passed or not by the Mac's clock: none, the helper's zone (the review
    // of task 393). A kept one keeps the zone it was written in.
    final onceAnew =
        rule != null && rule.startsWith('once ') && rule != _hadRule?.trim();
    return RoutineSettingsDraft(
      runner: runner,
      rule: rule,
      zone:
          !onceAnew &&
              rule != null &&
              (rule.startsWith('at ') || rule.startsWith('once '))
          ? zone
          : null,
      command: runner.hasCommand ? text(command) : null,
      agent: runner.hasAgent ? agent : null,
      // Claude Code's: codex has no logins of the window's.
      login: runner.hasAgent && agent == 'claude' ? login : null,
      model: runner.hasAgent ? text(model) : null,
      limit: limit == null ? null : limit! * 60,
      // The helper takes both off a rule by hand.
      away: !asksAway ? null : (away ? true : (_hadAway ? false : null)),
      onReturn: asksReturn && onReturn != _hadReturn ? (way: onReturn) : null,
      place: asksPlace ? place : null,
    );
  }

  @override
  void dispose() {
    for (final field in [rule, command, model, _count]) {
      field.dispose();
    }
    super.dispose();
  }
}

/// A change of a rule in its parts, from the rule as it stands.
typedef RoutineChoiceChange = void Function(
  RoutineRuleChoice Function(RoutineRuleChoice now) change,
);

/// The time of day of [choice], which a press changes in a picker.
Widget _routineTimeButton(
  BuildContext context,
  RoutineRuleChoice choice, {
  required bool enabled,
  required RoutineChoiceChange change,
}) => OutlinedButton.icon(
  key: const ValueKey('periodic-settings-at-time'),
  icon: const Icon(Icons.schedule, size: 16),
  label: Text(choice.time),
  onPressed: enabled
      ? () async {
          final picked = await showTimePicker(
            context: context,
            initialTime: TimeOfDay(hour: choice.hour, minute: choice.minute),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(alwaysUse24HourFormat: true),
              child: child!,
            ),
          );
          if (picked == null) return;
          change(
            (now) => now.copyWith(hour: picked.hour, minute: picked.minute),
          );
        }
      : null,
);

/// Why [form] cannot go as chosen, in red; none when it can. A moment of
/// one run says it under its date and time, other rules at the end.
Widget? _routineProblem(
  RoutineSettingsForm form,
  AppLocalizations words,
  ThemeData theme,
) => switch (form.problem(words)) {
  final problem? => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(
      problem,
      key: const ValueKey('periodic-settings-bad'),
      style: TextStyle(color: theme.colorScheme.error),
    ),
  ),
  null => null,
};

/// The date of [choice]'s one run, which a press changes in a calendar from
/// today on (task 393).
Widget _routineDateButton(
  BuildContext context,
  RoutineRuleChoice choice, {
  required bool enabled,
  required RoutineChoiceChange change,
}) {
  final now = clock.now();
  final today = DateTime(now.year, now.month, now.day);
  final on = DateTime(choice.year, choice.month, choice.day);
  final last = DateTime(today.year + 5, today.month, today.day);
  return OutlinedButton.icon(
    key: const ValueKey('periodic-settings-once-date'),
    icon: const Icon(Icons.calendar_today, size: 16),
    label: Text(formatDayWithYear(AppLocalizations.of(context)!, on, now: now)),
    onPressed: enabled
        ? () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: on.isBefore(today)
                  ? today
                  : on.isAfter(last)
                  ? last
                  : on,
              firstDate: today,
              lastDate: last,
            );
            if (picked == null) return;
            change(
              (now) => now.copyWith(
                year: picked.year,
                month: picked.month,
                day: picked.day,
              ),
            );
          }
        : null,
  );
}

/// [path] as a command's word: as it is when the shell takes it so, else in
/// single quotes.
String routineShellWord(String path) =>
    RegExp(r'^[A-Za-z0-9_./~+-]+$').hasMatch(path)
    ? path
    : "'${path.replaceAll("'", r"'\''")}'";

/// The events a routine waits for, a line each, and the least between its runs
/// (task 383).
class _RoutineEventFields extends StatelessWidget {
  const _RoutineEventFields({
    required this.choice,
    required this.deaf,
    required this.enabled,
    required this.change,
  });

  final RoutineRuleChoice choice;

  /// The kinds that never come as things stand ([RoutineChoices.deaf]).
  final Map<String, RoutineDeafness> deaf;
  final bool enabled;
  final RoutineChoiceChange change;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final quiet = Theme.of(context).textTheme.bodySmall;
    final events = choice.events;
    void put(int index, RoutineEventChoice event) =>
        change((now) => now.copyWith(events: [...now.events]..[index] = event));
    final asSettings = Duration(
      minutes: HelperNumbers.of(context, HelperNumber.routineIntervalMinutes),
    );
    final free = [
      for (final kind in routineEventKinds.keys)
        if (!events.any((event) => event.kind == kind)) kind,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (index, event) in events.indexed)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: DropdownButton<String>(
                          key: ValueKey('periodic-settings-event-$index'),
                          isExpanded: true,
                          value: event.kind,
                          onChanged: enabled
                              ? (kind) {
                                  if (kind == null) return;
                                  final has = routineEventKinds[kind]!;
                                  final kept = event.moments.intersection({
                                    ...has,
                                  });
                                  put(
                                    index,
                                    RoutineEventChoice(
                                      kind,
                                      kept.isEmpty ? {has.first} : kept,
                                    ),
                                  );
                                }
                              : null,
                          items: [
                            for (final kind in routineEventKinds.keys)
                              if (kind == event.kind || free.contains(kind))
                                DropdownMenuItem(
                                  value: kind,
                                  child: Text(
                                    deaf.containsKey(kind)
                                        ? words.trackerRoutineEventDeaf(
                                            routineEventName(words, kind),
                                          )
                                        : routineEventName(words, kind),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ),
                    if (events.length > 1)
                      IconButton(
                        key: ValueKey('periodic-settings-event-$index-off'),
                        icon: const Icon(Icons.close, size: 16),
                        tooltip: words.trackerRoutineEventOff,
                        onPressed: enabled
                            ? () => change(
                                (now) => now.copyWith(
                                  events: [...now.events]..removeAt(index),
                                ),
                              )
                            : null,
                      ),
                  ],
                ),
                if (deaf[event.kind] case final why?)
                  Text(
                    words.trackerRoutineDeaf(
                      why.name,
                      routineEventName(words, event.kind),
                    ),
                    key: ValueKey('periodic-settings-event-$index-deaf'),
                    style: quiet,
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final moment in routineEventKinds[event.kind]!)
                        FilterChip(
                          key: ValueKey(
                            'periodic-settings-event-$index-${moment.name}',
                          ),
                          label: Text(words.trackerRoutineMoment(moment.name)),
                          selected: event.moments.contains(moment),
                          showCheckmark: false,
                          onSelected: enabled
                              ? (on) => put(
                                  index,
                                  RoutineEventChoice(
                                    event.kind,
                                    on
                                        ? {...event.moments, moment}
                                        : ({...event.moments}..remove(moment)),
                                  ),
                                )
                              : null,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (free.isNotEmpty)
          TextButton.icon(
            key: const ValueKey('periodic-settings-event-more'),
            icon: const Icon(Icons.add, size: 16),
            label: Text(words.trackerRoutineEventMore),
            onPressed: enabled
                ? () => change(
                    (now) => now.copyWith(
                      events: [
                        ...now.events,
                        RoutineEventChoice(free.first, {
                          routineEventKinds[free.first]!.first,
                        }),
                      ],
                    ),
                  )
                : null,
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(words.trackerRoutineApart),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 248),
              child: DropdownButton<String?>(
                key: const ValueKey('periodic-settings-apart'),
                isExpanded: true,
                value: choice.apart,
                onChanged: enabled
                    ? (apart) =>
                          change((now) => now.copyWith(apart: () => apart))
                    : null,
                items: [
                  for (final apart in {
                    null,
                    '10m',
                    '30m',
                    '1h',
                    '3h',
                    '12h',
                    '1d',
                    choice.apart,
                  })
                    DropdownMenuItem(
                      value: apart,
                      child: Text(
                        apart == null
                            ? words.trackerRoutineApartAsSettings(
                                formatDuration(words, asSettings),
                              )
                            : words.trackerRoutineApartOf(
                                apart.substring(apart.length - 1),
                                int.parse(apart.substring(0, apart.length - 1)),
                              ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// The fields of [form], top to bottom; [enabled] false while it goes.
class RoutineSettingsFields extends StatelessWidget {
  const RoutineSettingsFields({
    super.key,
    required this.form,
    this.choices = const RoutineChoices(),
    this.enabled = true,
  });

  final RoutineSettingsForm form;
  final RoutineChoices choices;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final label = theme.textTheme.labelMedium;
    return ListenableBuilder(
      listenable: form,
      builder: (context, _) {
        final runner = form.runner;
        final choice = form.choice;
        Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Text(text, style: label),
        );
        Widget segments<T>(
          String key,
          List<(T, String, String)> options,
          T? selected,
          ValueChanged<T> chosen,
        ) => Align(
          alignment: AlignmentDirectional.centerStart,
          child: SegmentedButton<T>(
            key: ValueKey(key),
            showSelectedIcon: false,
            emptySelectionAllowed: true,
            segments: [
              for (final (value, said, valueKey) in options)
                ButtonSegment(
                  value: value,
                  label: Text(said, key: ValueKey(valueKey)),
                ),
            ],
            selected: {?selected},
            onSelectionChanged: enabled
                ? (picked) {
                    if (picked.isNotEmpty) chosen(picked.single);
                  }
                : null,
          ),
        );
        final kinds = form.kinds;
        final rule = <Widget>[
          // A new routine run by hand has no «When» (task 522).
          if (form.made != RoutineKind.manual)
            heading(words.trackerRoutineWhenLabel),
          // Chips, each as wide as its words, going onto a second line in a
          // narrow form: five kinds as equal segments broke their words there
          // (the owner at the trial of task 393: «не вмещается»).
          if (kinds.length > 1)
            Wrap(
              key: const ValueKey('periodic-settings-rule-kind'),
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final kind in kinds)
                  ChoiceChip(
                    label: Text(
                      words.trackerRoutineRuleKind(kind.name),
                      key: ValueKey('periodic-settings-rule-${kind.name}'),
                      softWrap: false,
                    ),
                    selected: choice?.kind == kind,
                    showCheckmark: false,
                    onSelected: enabled ? (_) => form.chooseKind(kind) : null,
                  ),
              ],
            ),
          if (choice == null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                words.trackerRoutineRawRule(form.rule.text),
                key: const ValueKey('periodic-settings-rule-raw'),
              ),
            )
          else if (choice.kind == RoutineRuleKind.every)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Text(words.trackerRoutineEveryWord),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 72,
                    child: TextField(
                      key: const ValueKey('periodic-settings-every-count'),
                      controller: form.count,
                      enabled: enabled,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(4),
                      ],
                      onChanged: form.countTyped,
                    ),
                  ),
                  const SizedBox(width: 8),
                  segments<RoutineUnit>(
                    'periodic-settings-every-unit',
                    [
                      for (final unit in RoutineUnit.values)
                        (
                          unit,
                          words.trackerRoutineUnit(unit.name),
                          'periodic-settings-unit-${unit.name}',
                        ),
                    ],
                    choice.unit,
                    (unit) =>
                        form.changeChoice((now) => now.copyWith(unit: unit)),
                  ),
                ],
              ),
            )
          else if (choice.kind == RoutineRuleKind.event)
            _RoutineEventFields(
              choice: choice,
              deaf: choices.deaf,
              enabled: enabled,
              change: form.changeChoice,
            )
          else if (choice.kind != RoutineRuleKind.manual) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  if (choice.kind == RoutineRuleKind.month) ...[
                    Text(words.trackerRoutineMonthDayWord),
                    const SizedBox(width: 8),
                    DropdownButton<int>(
                      key: const ValueKey('periodic-settings-month-day'),
                      value: choice.monthDay,
                      onChanged: enabled
                          ? (day) => form.changeChoice(
                              (now) => now.copyWith(monthDay: day),
                            )
                          : null,
                      items: [
                        for (var day = 1; day <= routineMonthDays; day++)
                          DropdownMenuItem<int>(
                            key: ValueKey('periodic-settings-month-day-$day'),
                            value: day,
                            child: Text('$day'),
                          ),
                      ],
                    ),
                    const SizedBox(width: 12),
                  ],
                  if (choice.kind == RoutineRuleKind.once) ...[
                    _routineDateButton(
                      context,
                      choice,
                      enabled: enabled,
                      change: form.changeChoice,
                    ),
                    const SizedBox(width: 8),
                  ],
                  _routineTimeButton(
                    context,
                    choice,
                    enabled: enabled,
                    change: form.changeChoice,
                  ),
                ],
              ),
            ),
            if (choice.kind == RoutineRuleKind.once)
              ?_routineProblem(form, words, theme),
            if (choice.kind == RoutineRuleKind.month && choice.shortMonths)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  words.trackerRoutineShortMonth('${choice.monthDay}'),
                  key: const ValueKey('periodic-settings-month-short'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (choice.kind == RoutineRuleKind.at)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final day in routineWeekdays)
                      FilterChip(
                        key: ValueKey('periodic-settings-day-$day'),
                        label: Text(words.trackerRoutineWeekday(day)),
                        selected: choice.days.contains(day),
                        showCheckmark: false,
                        onSelected: enabled
                            ? (on) => form.changeChoice(
                                (now) => now.copyWith(
                                  days: on
                                      ? {...now.days, day}
                                      : ({...now.days}..remove(day)),
                                ),
                              )
                            : null,
                      ),
                  ],
                ),
              ),
          ],
          // The condition over the rule (task 152), under «When».
          if (form.asksAway)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Checkbox(
                    key: const ValueKey('periodic-settings-away'),
                    value: form.away,
                    onChanged: enabled
                        ? (on) => form.setAway(on ?? false)
                        : null,
                  ),
                  Flexible(child: Text(routineOnlyAwayWords(words))),
                ],
              ),
            ),
          if (form.asksReturn)
            Padding(
              padding: const EdgeInsets.only(top: 2, left: 8),
              child: Row(
                children: [
                  Text(words.trackerRoutineOnReturnLabel),
                  const SizedBox(width: 8),
                  Flexible(
                    child: DropdownButton<AwayReturn?>(
                      key: const ValueKey('periodic-settings-return'),
                      value: form.onReturn,
                      isExpanded: true,
                      onChanged: enabled ? form.setOnReturn : null,
                      items: [
                        for (final way in [null, ...AwayReturn.values])
                          DropdownMenuItem<AwayReturn?>(
                            key: ValueKey(
                              'periodic-settings-return-'
                              '${way?.wire ?? 'settings'}',
                            ),
                            value: way,
                            child: Text(
                              way == null
                                  ? words.trackerRoutineOnReturnAsSettings(
                                      choices.awayReturn.wire,
                                    )
                                  : words.awayReturnName(way.wire),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ];
        // The project's, the shared one as such, then the window's own:
        // «Shared» runs under the shared login, whatever a new session in
        // the project is offered (review round 1 of task 84).
        final logins = [
          ...choices.logins.where((login) => !login.isShared),
          if (form.login case final folder?
              when folder != routineSharedLogin &&
                  !choices.logins.any((login) => login.directory == folder))
            LaunchLogin(directory: folder),
        ];
        final models = form.agent == 'claude'
            ? routineClaudeModels
            : const <String>[];
        final typedModel = form.model.text.trim();
        final otherModel =
            typedModel.isNotEmpty && !models.contains(typedModel);
        final limits = [
          ...routineLimitChoices,
          if (form.limit case final minutes?
              when !routineLimitChoices.contains(minutes))
            minutes,
        ]..sort();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            ...rule,
            heading(words.trackerRoutineRunnerLabel),
            // Chips as above: «Command, then agent» was cut in a third of the
            // tab's 480.
            Wrap(
              key: const ValueKey('periodic-settings-runner'),
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final kind in RoutineRunner.values)
                  ChoiceChip(
                    label: Text(
                      words.trackerRoutineRunnerChoice(kind.wire),
                      key: ValueKey('periodic-settings-runner-${kind.wire}'),
                      softWrap: false,
                    ),
                    selected: runner == kind,
                    showCheckmark: false,
                    onSelected: enabled ? (_) => form.setRunner(kind) : null,
                  ),
              ],
            ),
            if (runner.hasCommand)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('periodic-settings-command'),
                        controller: form.command,
                        enabled: enabled,
                        decoration: InputDecoration(
                          labelText: words.trackerRoutineCommandLabel,
                          // One with a choice of place says there what
                          // each gives it.
                          helperText: form.asksPlace
                              ? null
                              : words.trackerRoutineCommandHint,
                          helperMaxLines: 3,
                        ),
                      ),
                    ),
                    if (choices.chooseFile case final choose?) ...[
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: TextButton(
                          key: const ValueKey('periodic-settings-command-file'),
                          onPressed: enabled
                              ? () async {
                                  final file = await choose(
                                    choices.startingAt ?? '',
                                  );
                                  if (file == null) return;
                                  form.command.text = routineShellWord(file);
                                }
                              : null,
                          child: Text(words.trackerRoutineChooseFile),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            if (form.asksPlace) ...[
              heading(words.trackerRoutinePlaceLabel),
              Wrap(
                key: const ValueKey('periodic-settings-place'),
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final place in RoutinePlace.values)
                    ChoiceChip(
                      key: ValueKey('periodic-settings-place-${place.name}'),
                      label: Text(
                        words.trackerRoutinePlace(place.name),
                        softWrap: false,
                      ),
                      selected: form.place == place,
                      showCheckmark: false,
                      onSelected: enabled ? (_) => form.setPlace(place) : null,
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  words.trackerRoutinePlaceHint(form.place.name),
                  key: const ValueKey('periodic-settings-place-hint'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ] else if (form.placeLost)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  words.trackerRoutinePlaceLost,
                  key: const ValueKey('periodic-settings-place-lost'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (runner.hasAgent) ...[
              heading(words.trackerRoutineAgentLabel),
              segments<String>(
                'periodic-settings-agent',
                [
                  for (final agent in const ['claude', 'codex'])
                    (
                      agent,
                      routineAgentName(agent),
                      'periodic-settings-agent-$agent',
                    ),
                ],
                form.agent,
                form.setAgent,
              ),
              if (form.agent == 'claude') ...[
                heading(words.trackerRoutineLoginLabel),
                segments<String>(
                  'periodic-settings-login',
                  [
                    (
                      '',
                      words.trackerRoutineLoginProject,
                      'periodic-settings-login-project',
                    ),
                    (
                      routineSharedLogin,
                      words.loginShared,
                      'periodic-settings-login-$routineSharedLogin',
                    ),
                    for (final login in logins)
                      (
                        login.key,
                        login.word ?? login.key,
                        'periodic-settings-login-${login.key}',
                      ),
                  ],
                  form.login ?? '',
                  (key) => form.setLogin(key.isEmpty ? null : key),
                ),
              ],
              heading(words.trackerRoutineModelLabel),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    key: const ValueKey('periodic-settings-model-default'),
                    label: Text(words.trackerRoutineDefault),
                    selected: typedModel.isEmpty,
                    showCheckmark: false,
                    onSelected: enabled ? (_) => form.setModel('') : null,
                  ),
                  for (final model in models)
                    ChoiceChip(
                      key: ValueKey('periodic-settings-model-$model'),
                      label: Text(model),
                      selected: typedModel == model,
                      showCheckmark: false,
                      onSelected: enabled ? (_) => form.setModel(model) : null,
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: TextField(
                  key: const ValueKey('periodic-settings-model'),
                  controller: form.model,
                  enabled: enabled,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: words.trackerRoutineModelOther,
                    labelText: otherModel
                        ? words.trackerRoutineModelOther
                        : null,
                  ),
                ),
              ),
            ],
            // A run in a terminal has no limit (task 522).
            if (!form.place.inTerminal) ...[
              heading(words.trackerRoutineLimitLabel),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: DropdownButton<int?>(
                  key: const ValueKey('periodic-settings-limit'),
                  value: form.limit,
                  onChanged: enabled ? form.setLimit : null,
                  items: [
                    DropdownMenuItem<int?>(
                      key: const ValueKey('periodic-settings-limit-default'),
                      value: null,
                      child: Text(
                        words.trackerRoutineLimitDefault(
                          formatDuration(words, routineLimitByDefault(context)),
                        ),
                      ),
                    ),
                    for (final minutes in limits)
                      DropdownMenuItem<int?>(
                        key: ValueKey('periodic-settings-limit-$minutes'),
                        value: minutes,
                        child: Text(
                          formatDuration(words, Duration(minutes: minutes)),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (choice?.kind != RoutineRuleKind.once)
              ?_routineProblem(form, words, theme),
          ],
        );
      },
    );
  }
}

/// Asks the owner for [routine]'s settings: the ones it has, changed; none
/// when the dialog is left.
Future<RoutineSettingsDraft?> trackerAskRoutineSettings(
  BuildContext context,
  TrackerRoutine routine, {
  RoutineChoices choices = const RoutineChoices(),
}) => showAppDialog<RoutineSettingsDraft>(
  dialog: ActOf.routineSettings,
  context: context,
  builder: (context) =>
      _RoutineSettingsDialog(routine: routine, choices: choices),
);

class _RoutineSettingsDialog extends StatefulWidget {
  const _RoutineSettingsDialog({required this.routine, required this.choices});

  final TrackerRoutine routine;
  final RoutineChoices choices;

  @override
  State<_RoutineSettingsDialog> createState() => _RoutineSettingsDialogState();
}

class _RoutineSettingsDialogState extends State<_RoutineSettingsDialog> {
  late final _form = RoutineSettingsForm(from: widget.routine);

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  void _save() {
    // The fields say why under them.
    if (_form.problem(AppLocalizations.of(context)!) != null) return;
    Navigator.of(context).pop(_form.draft());
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return AppDialog(
      title: words.trackerRoutineSettingsTitle,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopCancel),
        ),
        ListenableBuilder(
          listenable: _form,
          builder: (context, _) => FilledButton(
            key: const ValueKey('periodic-settings-save'),
            onPressed: _form.problem(words) == null ? _save : null,
            child: Text(words.trackerRoutineSave),
          ),
        ),
      ],
      children: [RoutineSettingsFields(form: _form, choices: widget.choices)],
    );
  }
}

/// Asks the owner to allow [command] and [script], the text of the task's
/// `run.sh` (question 20 of task 84): true on Allow, false when the dialog
/// is left. For a session's edit (task 334), [commandWas] is the command
/// of now, shown above the one proposed when they differ, and [scriptWas]
/// the `run.sh` of now: the script is shown whole, the lines the edit adds
/// and removes marked. An empty [script] is none: the section is left out.
Future<bool> trackerAskAllowScript(
  BuildContext context, {
  required String command,
  required String script,
  String? commandWas,
  String? scriptWas,
  RoutinePlace place = RoutinePlace.background,
  RoutinePlace? placeWas,
}) async {
  final allowed = await showAppDialog<bool>(
    dialog: ActOf.routineAllow,
    context: context,
    builder: (context) {
      final words = AppLocalizations.of(context)!;
      final theme = Theme.of(context);
      final code = consoleTextStyle
          .toTextStyle(color: theme.colorScheme.onSurface)
          .copyWith(letterSpacing: 0);
      Widget block(String text, Key key) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(8),
        color: theme.colorScheme.surfaceContainerHighest,
        child: Text(text, key: key, style: code),
      );
      final brightness = theme.brightness;
      final added = code.copyWith(
        color: sectionHueColour(SectionHue.green, brightness),
      );
      final removed = code.copyWith(
        color: sectionHueColour(SectionHue.red, brightness),
        decoration: TextDecoration.lineThrough,
      );
      Widget marked(List<TrackerRequestLine> lines, Key key) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(8),
        color: theme.colorScheme.surfaceContainerHighest,
        child: Text.rich(
          key: key,
          TextSpan(
            style: code,
            children: [
              for (final (index, line) in lines.indexed)
                TextSpan(
                  text:
                      '${switch (line.fate) {
                        TrackerRequestLineFate.kept => '  ',
                        TrackerRequestLineFate.gone => '- ',
                        TrackerRequestLineFate.came => '+ ',
                      }}${line.text}'
                      '${index < lines.length - 1 ? '\n' : ''}',
                  style: switch (line.fate) {
                    TrackerRequestLineFate.kept => null,
                    TrackerRequestLineFate.gone => removed,
                    TrackerRequestLineFate.came => added,
                  },
                ),
            ],
          ),
        ),
      );
      final commandChanged = commandWas != null && commandWas != command;
      final scriptChanged = scriptWas != null && scriptWas != script;
      final placeChanged = placeWas != null && placeWas != place;
      return AppDialog(
        title: words.trackerRoutineAllowScriptTitle,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(words.stopCancel),
          ),
          FilledButton(
            key: const ValueKey('periodic-allow-script'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(words.trackerRoutineAllow),
          ),
        ],
        children: [
          Text(words.trackerRoutineCommandLabel),
          const SizedBox(height: 4),
          if (commandChanged) ...[
            Text(words.trackerEditAllowWas, style: theme.textTheme.bodySmall),
            const SizedBox(height: 2),
            block(
              commandWas.isEmpty ? words.trackerEditNoValue : commandWas,
              const ValueKey('periodic-allow-command-was'),
            ),
            const SizedBox(height: 6),
            Text(words.trackerEditAllowNow, style: theme.textTheme.bodySmall),
            const SizedBox(height: 2),
          ],
          block(command, const ValueKey('periodic-allow-command-text')),
          if (place.inTerminal || placeChanged) ...[
            const SizedBox(height: 12),
            Text(words.trackerRoutinePlaceLabel),
            const SizedBox(height: 4),
            if (placeChanged) ...[
              Text(words.trackerEditAllowWas, style: theme.textTheme.bodySmall),
              const SizedBox(height: 2),
              block(
                words.trackerRoutinePlace(placeWas.name),
                const ValueKey('periodic-allow-place-was'),
              ),
              const SizedBox(height: 6),
              Text(words.trackerEditAllowNow, style: theme.textTheme.bodySmall),
              const SizedBox(height: 2),
            ],
            block(
              words.trackerRoutinePlace(place.name),
              const ValueKey('periodic-allow-place-text'),
            ),
            const SizedBox(height: 4),
            // What the command may do there: more than in the background.
            Text(
              words.trackerRoutinePlaceHint(place.name),
              style: theme.textTheme.bodySmall,
            ),
          ],
          if (script.isNotEmpty || scriptChanged) ...[
            const SizedBox(height: 12),
            Text(
              scriptChanged
                  ? words.trackerEditAllowScriptText
                  : words.trackerRoutineAllowScriptText,
            ),
            const SizedBox(height: 4),
            if (scriptChanged)
              marked(
                trackerLineDiff(scriptWas, script),
                const ValueKey('periodic-allow-script-text'),
              )
            else
              block(script, const ValueKey('periodic-allow-script-text')),
          ],
        ],
      );
    },
  );
  return allowed ?? false;
}

/// [moment] as the field of the next run writes it, in the Mac's zone:
/// `2026-12-14 09:00`.
String routineFieldTime(DateTime moment) {
  final local = moment.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

/// The time [typed] in the field of the next run, in the Mac's zone; none
/// when it does not read.
DateTime? routineFieldMoment(String typed) {
  final match = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})[ T](\d{1,2}):(\d{2})$')
      .firstMatch(typed.trim());
  if (match == null) return null;
  final parts = [
    for (var group = 1; group <= 5; group++) int.parse(match[group]!),
  ];
  final moment = DateTime(parts[0], parts[1], parts[2], parts[3], parts[4]);
  // A day or an hour out of range rolls over in DateTime: not a time typed.
  if (moment.month != parts[1] ||
      moment.day != parts[2] ||
      moment.hour != parts[3] ||
      moment.minute != parts[4]) {
    return null;
  }
  return moment;
}

/// Asks the owner when the next run goes once, instead of the rule's, and

/// Asks the owner for a new moment of a routine of one run whose rule is
/// [rule] (task 393): its rule at the moment chosen, none when the dialog
/// is left. A moment that has passed is not taken.
Future<String?> trackerAskOnceAt(BuildContext context, {String? rule}) =>
    showAppDialog<String>(
      dialog: ActOf.onceAt,
      context: context,
      builder: (context) => _OnceAtDialog(rule: rule),
    );

class _OnceAtDialog extends StatefulWidget {
  const _OnceAtDialog({this.rule});

  final String? rule;

  @override
  State<_OnceAtDialog> createState() => _OnceAtDialogState();
}

class _OnceAtDialogState extends State<_OnceAtDialog> {
  // Its moment while ahead; one passed gives way to the first whole hour
  // an hour on.
  late var _choice = switch (RoutineRuleChoice.parse(widget.rule)) {
    final had?
        when had.kind == RoutineRuleKind.once &&
            had.moment.isAfter(clock.now()) =>
      had,
    _ => RoutineRuleChoice.onceAfter(clock.now()),
  };

  void _change(RoutineRuleChoice Function(RoutineRuleChoice now) change) =>
      setState(() => _choice = change(_choice));

  bool get _past => !_choice.moment.isAfter(clock.now());

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return AppDialog(
      title: words.trackerRoutineOnceAt,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const ValueKey('periodic-once-at-set'),
          onPressed: _past
              ? null
              : () => Navigator.of(context).pop(_choice.rule),
          child: Text(words.trackerRoutineSet),
        ),
      ],
      children: [
        Row(
          children: [
            _routineDateButton(
              context,
              _choice,
              enabled: true,
              change: _change,
            ),
            const SizedBox(width: 8),
            _routineTimeButton(
              context,
              _choice,
              enabled: true,
              change: _change,
            ),
          ],
        ),
        if (_past)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              words.trackerRoutineOncePast,
              key: const ValueKey('periodic-once-at-past'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }
}

/// why; [next] the one set now. None when the dialog is left.
Future<({DateTime next, String? reason})?> trackerAskRoutineNext(
  BuildContext context, {
  DateTime? next,
}) => showAppDialog<({DateTime next, String? reason})>(
  dialog: ActOf.routineNext,
  context: context,
  builder: (context) => _RoutineNextDialog(next: next),
);

class _RoutineNextDialog extends StatefulWidget {
  const _RoutineNextDialog({this.next});

  final DateTime? next;

  @override
  State<_RoutineNextDialog> createState() => _RoutineNextDialogState();
}

class _RoutineNextDialogState extends State<_RoutineNextDialog> {
  late final _when = TextEditingController(
    text: switch (widget.next) {
      final next? => routineFieldTime(next),
      null => '',
    },
  );
  final _why = TextEditingController();
  var _bad = false;

  @override
  void dispose() {
    _when.dispose();
    _why.dispose();
    super.dispose();
  }

  void _set() {
    final moment = routineFieldMoment(_when.text);
    if (moment == null) {
      setState(() => _bad = true);
      return;
    }
    final why = _why.text.trim();
    Navigator.of(context).pop((next: moment, reason: why.isEmpty ? null : why));
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return AppDialog(
      title: words.trackerRoutineNextTitle,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const ValueKey('periodic-next-set'),
          onPressed: _set,
          child: Text(words.trackerRoutineSet),
        ),
      ],
      children: [
        TextField(
          key: const ValueKey('periodic-next-when'),
          controller: _when,
          autofocus: true,
          decoration: InputDecoration(
            labelText: words.trackerRoutineNextLabel,
            hintText: words.trackerRoutineNextHint,
          ),
          onSubmitted: (_) => _set(),
        ),
        if (_bad)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              words.trackerRoutineNextBad,
              key: const ValueKey('periodic-next-bad'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('periodic-next-why'),
          controller: _why,
          decoration: InputDecoration(
            labelText: words.trackerRoutineReasonLabel,
          ),
          onSubmitted: (_) => _set(),
        ),
      ],
    );
  }
}
