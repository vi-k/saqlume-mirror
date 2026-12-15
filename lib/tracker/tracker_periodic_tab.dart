import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../app/formatting.dart';
import '../console/console_palette.dart' show consoleTextStyle;
import '../core/model/load_pause.dart';
import '../core/model/periodic_task.dart';
import '../l10n/app_localizations.dart';
import '../launch/launch_login.dart';
import '../panel/block_menu.dart' show panelMenuItemStyle, panelMenuStyle;
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/section_colours.dart' show SectionHue, sectionHueColour;
import '../shared/app_buttons.dart' show PlainPress;
import 'periodic_rule_choice.dart';
import 'tracker_bar.dart';
import 'tracker_edits.dart' show trackerLineDiff;
import 'tracker_model.dart' show PeriodicFormText, PeriodicSettingsDraft;
import 'tracker_page.dart' show TrackerRequestLine, TrackerRequestLineFate;
import 'tracker_periodic_words.dart';

// A periodic task's tab (task 84): the bar of its plate — its rule, who
// runs it, its limit and next time, the owner's buttons — the runs over
// its feed, and the dialogs of its settings and of its next run once. See
// «Окно» of `docs/records/2026-12-13-periodic-tasks-design.md`.

/// The name of a periodic task's agent as the window says it.
String periodicAgentName(String? agent) => switch (agent) {
  'claude' => 'Claude Code',
  'codex' => 'Codex',
  null || '' => '?',
  final other => other,
};

/// What runs [periodic], in a line: its command, its agent and model, or
/// both.
String periodicRunnerLine(TrackerPeriodic periodic) {
  final agent = [
    periodicAgentName(periodic.agent),
    ?periodic.model,
  ].join(' · ');
  final command = periodic.command ?? '?';
  return switch (periodic.runner) {
    PeriodicRunner.command => command,
    PeriodicRunner.agent => agent,
    PeriodicRunner.commandThenAgent => '$command → $agent',
  };
}

/// The bar along the bottom of a periodic task's plate: its rule, who runs
/// it, its limit and, while it is open, its next time, each a sign and its
/// value; then the owner's buttons. A callback left null leaves its
/// property only shown and its button out: an archived task's tab, or one
/// the window does not change, shows the properties alone.
class TrackerPeriodicBar extends StatelessWidget {
  const TrackerPeriodicBar({
    super.key,
    required this.periodic,
    required this.look,
    this.commandChanged = false,
    this.runNote,
    this.onPauseRun,
    this.onGoOnRun,
    this.onSettings,
    this.onNextOnce,
    this.onRunNow,
    this.onPause,
    this.onResume,
    this.onAllow,
    this.onClose,
  });

  final TrackerPeriodic periodic;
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
  final VoidCallback? onRunNow;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onAllow;

  /// Closed as done or dropped, from the menu of Close.
  final ValueChanged<PeriodicStatus>? onClose;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final now = clock.now();
    final p = periodic;
    String tip(String what) =>
        onSettings == null ? what : words.trackerPeriodicBarEdit(what);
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

    final ruleWords = periodicRuleWords(words, p.rule);
    final ruleSaid = words.trackerPeriodicBarRule(p.rule ?? ruleWords);
    final zone = p.zone;
    final ruleTip = zone != null && (p.rule ?? '').trim().startsWith('at ')
        ? words.trackerPeriodicBarZone(ruleSaid, zone)
        : ruleSaid;
    final login = p.login;
    final runnerTip = [
      words.trackerPeriodicBarRunner(p.runner.wire),
      periodicRunnerLine(p),
      if (login != null && p.runner.hasAgent)
        words.trackerPeriodicBarLogin(
          login == periodicSharedLogin ? words.loginShared : login,
        ),
    ].join(': ');
    final limit = formatDuration(
      words,
      Duration(seconds: p.limit > 0 ? p.limit : 2 * 3600),
    );
    final next = p.next;
    final reason = p.nextReason;
    final properties = <Widget>[
      TrackerBarButton(
        key: const ValueKey('tracker-periodic-rule'),
        tip: tip(ruleTip),
        quiet: look.quiet,
        onTap: onSettings,
        children: [sign(AgentSign.repeat), value(ruleWords)],
      ),
      trackerBarSeparator(look.quiet),
      TrackerBarButton(
        key: const ValueKey('tracker-periodic-runner'),
        tip: tip(runnerTip),
        quiet: look.quiet,
        onTap: onSettings,
        children: [
          sign(p.runner.hasAgent ? AgentSign.robot : AgentSign.shell),
          value(periodicRunnerLine(p)),
        ],
      ),
      trackerBarSeparator(look.quiet),
      TrackerBarButton(
        key: const ValueKey('tracker-periodic-limit'),
        tip: tip(words.trackerPeriodicBarLimit(limit)),
        quiet: look.quiet,
        onTap: onSettings,
        children: [sign(AgentSign.stop), value(limit)],
      ),
      // The condition over the rule (task 152).
      if (p.whenAway) ...[
        trackerBarSeparator(look.quiet),
        TrackerBarButton(
          key: const ValueKey('tracker-periodic-away'),
          tip: tip(words.trackerPeriodicOnlyAway),
          quiet: look.quiet,
          onTap: onSettings,
          children: [value(words.trackerPeriodicOnlyAway)],
        ),
      ],
      if (runNote case final note?) ...[
        trackerBarSeparator(look.quiet),
        KeyedSubtree(
          key: const ValueKey('tracker-periodic-run-note'),
          child: value(note),
        ),
      ],
      if (p.status == PeriodicStatus.open && next != null) ...[
        trackerBarSeparator(look.quiet),
        TrackerBarButton(
          key: const ValueKey('tracker-periodic-next'),
          tip: reason == null
              ? words.trackerPeriodicBarNext(
                  formatTimeNear(words, next, now: now),
                )
              : words.trackerPeriodicBarNextWhy(
                  formatTimeNear(words, next, now: now),
                  reason,
                ),
          quiet: look.quiet,
          onTap: onNextOnce,
          children: [
            sign(AgentSign.clock),
            value(periodicNextWords(words, next, now: now)),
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
          words.trackerPeriodicAllow,
          allow,
          tip: words.trackerPeriodicAllowTip(p.command ?? '?'),
          colour: theme.colorScheme.error,
        ),
      if (onRunNow case final run?)
        action(
          'tracker-periodic-run-now',
          AgentSign.play,
          words.trackerPeriodicRunNow,
          run,
        ),
      if (onPauseRun case final pause?)
        action(
          'tracker-periodic-pause-run',
          AgentSign.pause,
          words.trackerPeriodicPauseRun,
          pause,
          tip: words.rowActionPauseRun,
        ),
      if (onGoOnRun case final goOn?)
        action(
          'tracker-periodic-go-on',
          AgentSign.play,
          words.trackerPeriodicGoOn,
          goOn,
          tip: words.rowActionGoOnRun,
        ),
      if (onPause case final pause?)
        action(
          'tracker-periodic-pause',
          AgentSign.pauseRing,
          words.trackerPeriodicPause,
          pause,
        ),
      if (onResume case final resume?)
        action(
          'tracker-periodic-resume',
          AgentSign.play,
          words.trackerPeriodicResume,
          resume,
        ),
      if (close != null)
        MenuAnchor(
          style: panelMenuStyle(theme),
          menuChildren: [
            for (final status in [PeriodicStatus.done, PeriodicStatus.dropped])
              MenuItemButton(
                key: ValueKey('tracker-periodic-close-${status.wire}'),
                style: panelMenuItemStyle(theme),
                onPressed: () => close(status),
                child: Text(words.trackerPeriodicCloseAs(status.wire)),
              ),
          ],
          builder: (context, menu, _) => TrackerBarButton(
            key: const ValueKey('tracker-periodic-close'),
            tip: words.trackerPeriodicClose,
            menu: true,
            lit: menu.isOpen,
            quiet: look.quiet,
            onTap: () => menu.isOpen ? menu.close() : menu.open(),
            children: [
              sign(AgentSign.cross),
              Text(words.trackerPeriodicClose, style: look.value),
            ],
          ),
        ),
    ];
    return Wrap(
      key: const ValueKey('tracker-periodic-bar'),
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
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
class TrackerPeriodicRuns extends StatelessWidget {
  const TrackerPeriodicRuns({
    super.key,
    required this.runs,
    required this.count,
    required this.style,
    required this.quiet,
    this.going = false,
    this.stands = false,
    this.onOpenLog,
    this.consoleOf,
  });

  /// As the helper gave them, the oldest first.
  final List<PeriodicRunLine> runs;

  /// Whether a run goes on: with none ended, it is the first.
  final bool going;

  /// Whether that run stands (task 152).
  final bool stands;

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
    final lineHeight = (style.fontSize ?? 12) * (style.height ?? 1.4) + 4;
    final quietStyle = style.copyWith(color: quiet);
    final link = style.copyWith(
      color: Theme.of(context).colorScheme.primary,
      decoration: TextDecoration.underline,
    );
    Widget row(PeriodicRunLine run) {
      final took = run.outcome == PeriodicOutcome.missed
          ? null
          : formatDuration(words, run.ended.difference(run.started));
      final by = words.trackerPeriodicRunBy(run.by.name);
      final next = run.next;
      final reason = run.nextReason;
      final line = [
        formatTimeNear(words, run.ended, now: now),
        ?took,
        if (by.isNotEmpty) by,
        periodicRunOutcomeWords(words, run),
        if (next != null && reason != null)
          words.trackerPeriodicRunNext(
            formatTimeNear(words, next, now: now),
            reason,
          ),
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
                  style: run.outcome == PeriodicOutcome.failed
                      ? style.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        )
                      : style,
                ),
              ),
              if (path != null && open != null) ...[
                const SizedBox(width: 8),
                Text(
                  words.trackerPeriodicRunLog,
                  key: ValueKey('tracker-periodic-run-log-${run.id}'),
                  style: link,
                ),
              ] else if (run.log != null) ...[
                const SizedBox(width: 8),
                Text(
                  words.trackerPeriodicRunLogGone,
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
                  child: Text(words.trackerPeriodicRunConsole, style: link),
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
        Text(
          words.trackerPeriodicRuns(count),
          style: quietStyle.copyWith(fontWeight: FontWeight.w600),
        ),
        if (newest.isEmpty)
          Text(
            !going
                ? words.trackerPeriodicNoRuns
                : stands
                ? words.trackerPeriodicFirstRunPaused
                : words.trackerPeriodicFirstRun,
            style: quietStyle,
          )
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
final class PeriodicSettingsForm extends ChangeNotifier {
  PeriodicSettingsForm({TrackerPeriodic? from})
    : runner = from?.runner ?? PeriodicRunner.command,
      agent = from?.agent ?? 'claude',
      zone = from?.zone,
      rule = TextEditingController(text: from?.rule ?? 'every 30m'),
      command = TextEditingController(text: from?.command ?? ''),
      login = from?.login,
      model = TextEditingController(text: from?.model ?? ''),
      limit = from == null || from.limit <= 0 ? null : from.limit ~/ 60,
      away = from?.whenAway ?? false,
      onReturn = from?.onReturn,
      _hadAway = from?.whenAway ?? false,
      _hadReturn = from?.onReturn {
    _choice = PeriodicRuleChoice.parse(rule.text);
    _count.text = '${_choice?.count ?? 30}';
  }

  /// The fields as a new periodic task's draft keeps them.
  PeriodicSettingsForm.ofText(PeriodicFormText text)
    : runner = text.runner,
      agent = text.agent,
      zone = null,
      rule = TextEditingController(text: text.rule),
      command = TextEditingController(text: text.command),
      login = text.login.trim().isEmpty ? null : text.login.trim(),
      model = TextEditingController(text: text.model),
      limit = int.tryParse(text.limit.trim()),
      away = text.away,
      onReturn = text.onReturn {
    _choice = PeriodicRuleChoice.parse(rule.text);
    _count.text = '${_choice?.count ?? 30}';
  }

  PeriodicRunner runner;
  String agent;

  /// The fields as chosen, for a new periodic task's draft.
  PeriodicFormText get text => (
    runner: runner,
    agent: agent,
    rule: rule.text,
    command: command.text,
    login: login ?? '',
    model: model.text,
    limit: limit == null ? '' : '$limit',
    away: away,
    onReturn: onReturn,
  );

  /// Told when a choice or a field changes.
  Listenable get changes => Listenable.merge([this, command, model]);

  /// The zone its header had: kept for a rule by a time of day, which the
  /// helper reads in the Mac's zone when none is said.
  final String? zone;

  /// The rule as its header writes it, kept as [choice] makes it.
  final TextEditingController rule;
  final TextEditingController command;

  /// The login's folder, [periodicSharedLogin] for the shared login, none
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

  void setOnReturn(AwayReturn? value) {
    onReturn = value;
    notifyListeners();
  }

  /// Whether the way of a return is asked: for a command that runs while
  /// the owner is away; a session's run goes on whatever it says.
  bool get asksReturn => away && runner.hasCommand;

  void setAway(bool value) {
    away = value;
    notifyListeners();
  }

  /// The rule in its parts; none for a rule written by hand the form cannot
  /// show, kept as it is until another is chosen.
  PeriodicRuleChoice? get choice => _choice;
  PeriodicRuleChoice? _choice;

  /// The interval's count as typed.
  TextEditingController get count => _count;
  final _count = TextEditingController();

  void setChoice(PeriodicRuleChoice value) {
    _choice = value;
    rule.text = value.rule;
    notifyListeners();
  }

  /// The rule changed by [change], from the rule as it stands now rather
  /// than as the fields last drew it: a press can come before they redraw.
  void changeChoice(
    PeriodicRuleChoice Function(PeriodicRuleChoice choice) change,
  ) => setChoice(change(_choice ?? PeriodicRuleChoice.fresh));

  /// The interval's count typed: the rule follows it.
  void countTyped(String typed) {
    final value = int.tryParse(typed.trim()) ?? 0;
    final choice = _choice ?? PeriodicRuleChoice.fresh;
    setChoice(choice.copyWith(kind: PeriodicRuleKind.every, count: value));
  }

  void setRunner(PeriodicRunner value) {
    runner = value;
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
  /// day on no day; none when they can.
  String? problem(AppLocalizations words) {
    final choice = _choice;
    if (choice == null || choice.complete) return null;
    return choice.kind == PeriodicRuleKind.at
        ? words.trackerPeriodicNoDays
        : words.trackerPeriodicNoCount;
  }

  /// The settings as chosen; the helper judges the rule and the command.
  PeriodicSettingsDraft draft() {
    String? text(TextEditingController field) {
      final typed = field.text.trim();
      return typed.isEmpty ? null : typed;
    }

    final rule = text(this.rule);
    return PeriodicSettingsDraft(
      runner: runner,
      rule: rule,
      zone: rule != null && rule.startsWith('at ') ? zone : null,
      command: runner.hasCommand ? text(command) : null,
      agent: runner.hasAgent ? agent : null,
      // Claude Code's: codex has no logins of the window's.
      login: runner.hasAgent && agent == 'claude' ? login : null,
      model: runner.hasAgent ? text(model) : null,
      limit: limit == null ? null : limit! * 60,
      away: away ? true : (_hadAway ? false : null),
      onReturn: asksReturn && onReturn != _hadReturn ? (way: onReturn) : null,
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

/// [path] as a command's word: as it is when the shell takes it so, else in
/// single quotes.
String periodicShellWord(String path) =>
    RegExp(r'^[A-Za-z0-9_./~+-]+$').hasMatch(path)
    ? path
    : "'${path.replaceAll("'", r"'\''")}'";

/// The fields of [form], top to bottom; [enabled] false while it goes.
class PeriodicSettingsFields extends StatelessWidget {
  const PeriodicSettingsFields({
    super.key,
    required this.form,
    this.choices = const PeriodicChoices(),
    this.enabled = true,
  });

  final PeriodicSettingsForm form;
  final PeriodicChoices choices;
  final bool enabled;

  /// The time of day of [choice], which a press changes in a picker.
  Widget _time(BuildContext context, PeriodicRuleChoice choice) =>
      OutlinedButton.icon(
        key: const ValueKey('periodic-settings-at-time'),
        icon: const Icon(Icons.schedule, size: 16),
        label: Text(choice.time),
        onPressed: enabled
            ? () async {
                final picked = await showTimePicker(
                  context: context,
                  initialTime: TimeOfDay(
                    hour: choice.hour,
                    minute: choice.minute,
                  ),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(alwaysUse24HourFormat: true),
                    child: child!,
                  ),
                );
                if (picked == null) return;
                form.changeChoice(
                  (now) =>
                      now.copyWith(hour: picked.hour, minute: picked.minute),
                );
              }
            : null,
      );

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
        final rule = <Widget>[
          heading(words.trackerPeriodicWhenLabel),
          segments<PeriodicRuleKind>(
            'periodic-settings-rule-kind',
            [
              for (final kind in PeriodicRuleKind.values)
                (
                  kind,
                  words.trackerPeriodicRuleKind(kind.name),
                  'periodic-settings-rule-${kind.name}',
                ),
            ],
            choice?.kind,
            (kind) => form.changeChoice((now) => now.copyWith(kind: kind)),
          ),
          if (choice == null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                words.trackerPeriodicRawRule(form.rule.text),
                key: const ValueKey('periodic-settings-rule-raw'),
              ),
            )
          else if (choice.kind == PeriodicRuleKind.every)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Text(words.trackerPeriodicEveryWord),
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
                  segments<PeriodicUnit>(
                    'periodic-settings-every-unit',
                    [
                      for (final unit in PeriodicUnit.values)
                        (
                          unit,
                          words.trackerPeriodicUnit(unit.name),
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
          else ...[
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  if (choice.kind == PeriodicRuleKind.month) ...[
                    Text(words.trackerPeriodicMonthDayWord),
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
                        for (var day = 1; day <= periodicMonthDays; day++)
                          DropdownMenuItem<int>(
                            key: ValueKey('periodic-settings-month-day-$day'),
                            value: day,
                            child: Text('$day'),
                          ),
                      ],
                    ),
                    const SizedBox(width: 12),
                  ],
                  _time(context, choice),
                ],
              ),
            ),
            if (choice.kind == PeriodicRuleKind.month && choice.shortMonths)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  words.trackerPeriodicShortMonth('${choice.monthDay}'),
                  key: const ValueKey('periodic-settings-month-short'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (choice.kind == PeriodicRuleKind.at)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final day in periodicWeekdays)
                      FilterChip(
                        key: ValueKey('periodic-settings-day-$day'),
                        label: Text(words.trackerPeriodicWeekday(day)),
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
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Checkbox(
                  key: const ValueKey('periodic-settings-away'),
                  value: form.away,
                  onChanged: enabled ? (on) => form.setAway(on ?? false) : null,
                ),
                Flexible(child: Text(words.trackerPeriodicOnlyAway)),
              ],
            ),
          ),
          if (form.asksReturn)
            Padding(
              padding: const EdgeInsets.only(top: 2, left: 8),
              child: Row(
                children: [
                  Text(words.trackerPeriodicOnReturnLabel),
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
                                  ? words.trackerPeriodicOnReturnAsSettings(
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
              when folder != periodicSharedLogin &&
                  !choices.logins.any((login) => login.directory == folder))
            LaunchLogin(directory: folder),
        ];
        final models = form.agent == 'claude'
            ? periodicClaudeModels
            : const <String>[];
        final typedModel = form.model.text.trim();
        final otherModel =
            typedModel.isNotEmpty && !models.contains(typedModel);
        final limits = [
          ...periodicLimitChoices,
          if (form.limit case final minutes?
              when !periodicLimitChoices.contains(minutes))
            minutes,
        ]..sort();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            ...rule,
            heading(words.trackerPeriodicRunnerLabel),
            segments<PeriodicRunner>(
              'periodic-settings-runner',
              [
                for (final kind in PeriodicRunner.values)
                  (
                    kind,
                    words.trackerPeriodicRunnerChoice(kind.wire),
                    'periodic-settings-runner-${kind.wire}',
                  ),
              ],
              runner,
              form.setRunner,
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
                          labelText: words.trackerPeriodicCommandLabel,
                          helperText: words.trackerPeriodicCommandHint,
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
                                  form.command.text = periodicShellWord(file);
                                }
                              : null,
                          child: Text(words.trackerPeriodicChooseFile),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            if (runner.hasAgent) ...[
              heading(words.trackerPeriodicAgentLabel),
              segments<String>(
                'periodic-settings-agent',
                [
                  for (final agent in const ['claude', 'codex'])
                    (
                      agent,
                      periodicAgentName(agent),
                      'periodic-settings-agent-$agent',
                    ),
                ],
                form.agent,
                form.setAgent,
              ),
              if (form.agent == 'claude') ...[
                heading(words.trackerPeriodicLoginLabel),
                segments<String>(
                  'periodic-settings-login',
                  [
                    (
                      '',
                      words.trackerPeriodicLoginProject,
                      'periodic-settings-login-project',
                    ),
                    (
                      periodicSharedLogin,
                      words.loginShared,
                      'periodic-settings-login-$periodicSharedLogin',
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
              heading(words.trackerPeriodicModelLabel),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    key: const ValueKey('periodic-settings-model-default'),
                    label: Text(words.trackerPeriodicDefault),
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
                    hintText: words.trackerPeriodicModelOther,
                    labelText: otherModel
                        ? words.trackerPeriodicModelOther
                        : null,
                  ),
                ),
              ),
            ],
            heading(words.trackerPeriodicLimitLabel),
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
                    child: Text(words.trackerPeriodicLimitDefault),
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
            if (form.problem(words) case final problem?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  problem,
                  key: const ValueKey('periodic-settings-bad'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Asks the owner for [periodic]'s settings: the ones it has, changed; none
/// when the dialog is left.
Future<PeriodicSettingsDraft?> trackerAskPeriodicSettings(
  BuildContext context,
  TrackerPeriodic periodic, {
  PeriodicChoices choices = const PeriodicChoices(),
}) => showAppDialog<PeriodicSettingsDraft>(
  dialog: ActOf.periodicSettings,
  context: context,
  builder: (context) =>
      _PeriodicSettingsDialog(periodic: periodic, choices: choices),
);

class _PeriodicSettingsDialog extends StatefulWidget {
  const _PeriodicSettingsDialog({
    required this.periodic,
    required this.choices,
  });

  final TrackerPeriodic periodic;
  final PeriodicChoices choices;

  @override
  State<_PeriodicSettingsDialog> createState() =>
      _PeriodicSettingsDialogState();
}

class _PeriodicSettingsDialogState extends State<_PeriodicSettingsDialog> {
  late final _form = PeriodicSettingsForm(from: widget.periodic);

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
      title: words.trackerPeriodicSettingsTitle,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const ValueKey('periodic-settings-save'),
          onPressed: _save,
          child: Text(words.trackerPeriodicSave),
        ),
      ],
      children: [PeriodicSettingsFields(form: _form, choices: widget.choices)],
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
}) async {
  final allowed = await showAppDialog<bool>(
    dialog: ActOf.periodicAllow,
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
      return AppDialog(
        title: words.trackerPeriodicAllowScriptTitle,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(words.stopCancel),
          ),
          FilledButton(
            key: const ValueKey('periodic-allow-script'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(words.trackerPeriodicAllow),
          ),
        ],
        children: [
          Text(words.trackerPeriodicCommandLabel),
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
          if (script.isNotEmpty || scriptChanged) ...[
            const SizedBox(height: 12),
            Text(
              scriptChanged
                  ? words.trackerEditAllowScriptText
                  : words.trackerPeriodicAllowScriptText,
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
String periodicFieldTime(DateTime moment) {
  final local = moment.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

/// The time [typed] in the field of the next run, in the Mac's zone; none
/// when it does not read.
DateTime? periodicFieldMoment(String typed) {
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
/// why; [next] the one set now. None when the dialog is left.
Future<({DateTime next, String? reason})?> trackerAskPeriodicNext(
  BuildContext context, {
  DateTime? next,
}) => showAppDialog<({DateTime next, String? reason})>(
  dialog: ActOf.periodicNext,
  context: context,
  builder: (context) => _PeriodicNextDialog(next: next),
);

class _PeriodicNextDialog extends StatefulWidget {
  const _PeriodicNextDialog({this.next});

  final DateTime? next;

  @override
  State<_PeriodicNextDialog> createState() => _PeriodicNextDialogState();
}

class _PeriodicNextDialogState extends State<_PeriodicNextDialog> {
  late final _when = TextEditingController(
    text: switch (widget.next) {
      final next? => periodicFieldTime(next),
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
    final moment = periodicFieldMoment(_when.text);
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
      title: words.trackerPeriodicNextTitle,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const ValueKey('periodic-next-set'),
          onPressed: _set,
          child: Text(words.trackerPeriodicSet),
        ),
      ],
      children: [
        TextField(
          key: const ValueKey('periodic-next-when'),
          controller: _when,
          autofocus: true,
          decoration: InputDecoration(
            labelText: words.trackerPeriodicNextLabel,
            hintText: words.trackerPeriodicNextHint,
          ),
          onSubmitted: (_) => _set(),
        ),
        if (_bad)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              words.trackerPeriodicNextBad,
              key: const ValueKey('periodic-next-bad'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('periodic-next-why'),
          controller: _why,
          decoration: InputDecoration(
            labelText: words.trackerPeriodicReasonLabel,
          ),
          onSubmitted: (_) => _set(),
        ),
      ],
    );
  }
}
