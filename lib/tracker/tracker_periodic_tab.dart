import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_dialog.dart';
import '../app/formatting.dart';
import '../core/model/periodic_task.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart' show panelMenuItemStyle, panelMenuStyle;
import '../panel/blocks/agent_marks.dart';
import '../shared/app_buttons.dart' show PlainPress;
import 'tracker_bar.dart';
import 'tracker_model.dart' show PeriodicFormText, PeriodicSettingsDraft;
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
        words.trackerPeriodicBarLogin(login),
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
    this.onOpenLog,
    this.consoleOf,
  });

  /// As the helper gave them, the oldest first.
  final List<PeriodicRunLine> runs;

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
          Text(words.trackerPeriodicNoRuns, style: quietStyle)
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
/// for a new one's tab: its rule, who runs it, its command, its agent with
/// its login and model, its limit in minutes.
final class PeriodicSettingsForm extends ChangeNotifier {
  PeriodicSettingsForm({TrackerPeriodic? from})
    : runner = from?.runner ?? PeriodicRunner.command,
      agent = from?.agent ?? 'claude',
      zone = from?.zone,
      rule = TextEditingController(text: from?.rule ?? ''),
      command = TextEditingController(text: from?.command ?? ''),
      login = TextEditingController(text: from?.login ?? ''),
      model = TextEditingController(text: from?.model ?? ''),
      limit = TextEditingController(
        text: from == null || from.limit <= 0 ? '' : '${from.limit ~/ 60}',
      );

  /// The fields as a new periodic task's draft keeps them.
  PeriodicSettingsForm.ofText(PeriodicFormText text)
    : runner = text.runner,
      agent = text.agent,
      zone = null,
      rule = TextEditingController(text: text.rule),
      command = TextEditingController(text: text.command),
      login = TextEditingController(text: text.login),
      model = TextEditingController(text: text.model),
      limit = TextEditingController(text: text.limit);

  PeriodicRunner runner;
  String agent;

  /// The fields as typed, for a new periodic task's draft.
  PeriodicFormText get text => (
    runner: runner,
    agent: agent,
    rule: rule.text,
    command: command.text,
    login: login.text,
    model: model.text,
    limit: limit.text,
  );

  /// Told when a choice or a field changes.
  Listenable get changes =>
      Listenable.merge([this, rule, command, login, model, limit]);

  /// The zone its header had: kept for a rule by a time of day, which the
  /// helper reads in the Mac's zone when none is said.
  final String? zone;
  final TextEditingController rule;
  final TextEditingController command;
  final TextEditingController login;
  final TextEditingController model;
  final TextEditingController limit;

  void setRunner(PeriodicRunner value) {
    runner = value;
    notifyListeners();
  }

  void setAgent(String value) {
    agent = value;
    notifyListeners();
  }

  /// The minutes of the limit, null for the default; a value that is not a
  /// whole number from 1 to 1440 is [limitBad].
  int? get _minutes => int.tryParse(limit.text.trim());
  bool get limitBad {
    final typed = limit.text.trim();
    if (typed.isEmpty) return false;
    final minutes = _minutes;
    return minutes == null || minutes < 1 || minutes > 24 * 60;
  }

  /// The settings as typed; the helper judges the rule and the command.
  PeriodicSettingsDraft draft() {
    String? text(TextEditingController field) {
      final typed = field.text.trim();
      return typed.isEmpty ? null : typed;
    }

    final rule = text(this.rule);
    final minutes = limit.text.trim().isEmpty ? null : _minutes;
    return PeriodicSettingsDraft(
      runner: runner,
      rule: rule,
      zone: rule != null && rule.startsWith('at ') ? zone : null,
      command: runner.hasCommand ? text(command) : null,
      agent: runner.hasAgent ? agent : null,
      // Claude Code's: codex has no logins of the window's.
      login: runner.hasAgent && agent == 'claude' ? text(login) : null,
      model: runner.hasAgent ? text(model) : null,
      limit: minutes == null ? null : minutes * 60,
    );
  }

  @override
  void dispose() {
    for (final field in [rule, command, login, model, limit]) {
      field.dispose();
    }
    super.dispose();
  }
}

/// The fields of [form], top to bottom; [enabled] false while it goes.
class PeriodicSettingsFields extends StatelessWidget {
  const PeriodicSettingsFields({
    super.key,
    required this.form,
    this.enabled = true,
  });

  final PeriodicSettingsForm form;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: form,
      builder: (context, _) {
        final runner = form.runner;
        Widget field(
          String key,
          TextEditingController controller,
          String label, {
          String? hint,
          String? help,
          TextInputType? keyboard,
        }) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: TextField(
            key: ValueKey(key),
            controller: controller,
            enabled: enabled,
            keyboardType: keyboard,
            decoration: InputDecoration(
              labelText: label,
              hintText: hint,
              helperText: help,
              helperMaxLines: 3,
            ),
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            field(
              'periodic-settings-rule',
              form.rule,
              words.trackerPeriodicRuleLabel,
              hint: words.trackerPeriodicRuleHint,
            ),
            const SizedBox(height: 12),
            SegmentedButton<PeriodicRunner>(
              key: const ValueKey('periodic-settings-runner'),
              showSelectedIcon: false,
              segments: [
                for (final kind in PeriodicRunner.values)
                  ButtonSegment(
                    value: kind,
                    label: Text(
                      words.trackerPeriodicRunnerChoice(kind.wire),
                      key: ValueKey('periodic-settings-runner-${kind.wire}'),
                    ),
                  ),
              ],
              selected: {runner},
              onSelectionChanged: enabled
                  ? (chosen) => form.setRunner(chosen.single)
                  : null,
            ),
            if (runner.hasCommand)
              field(
                'periodic-settings-command',
                form.command,
                words.trackerPeriodicCommandLabel,
                help: words.trackerPeriodicCommandHint,
              ),
            if (runner.hasAgent) ...[
              const SizedBox(height: 12),
              SegmentedButton<String>(
                key: const ValueKey('periodic-settings-agent'),
                showSelectedIcon: false,
                segments: [
                  for (final agent in const ['claude', 'codex'])
                    ButtonSegment(
                      value: agent,
                      label: Text(
                        periodicAgentName(agent),
                        key: ValueKey('periodic-settings-agent-$agent'),
                      ),
                    ),
                ],
                selected: {form.agent},
                onSelectionChanged: enabled
                    ? (chosen) => form.setAgent(chosen.single)
                    : null,
              ),
              if (form.agent == 'claude')
                field(
                  'periodic-settings-login',
                  form.login,
                  words.trackerPeriodicLoginLabel,
                  hint: words.trackerPeriodicDefaultHint,
                ),
              field(
                'periodic-settings-model',
                form.model,
                words.trackerPeriodicModelLabel,
                hint: words.trackerPeriodicDefaultHint,
              ),
            ],
            field(
              'periodic-settings-limit',
              form.limit,
              words.trackerPeriodicLimitLabel,
              hint: words.trackerPeriodicDefaultHint,
              keyboard: TextInputType.number,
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
  TrackerPeriodic periodic,
) => showDialog<PeriodicSettingsDraft>(
  context: context,
  builder: (context) => _PeriodicSettingsDialog(periodic: periodic),
);

class _PeriodicSettingsDialog extends StatefulWidget {
  const _PeriodicSettingsDialog({required this.periodic});

  final TrackerPeriodic periodic;

  @override
  State<_PeriodicSettingsDialog> createState() =>
      _PeriodicSettingsDialogState();
}

class _PeriodicSettingsDialogState extends State<_PeriodicSettingsDialog> {
  late final _form = PeriodicSettingsForm(from: widget.periodic);
  var _limitBad = false;

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  void _save() {
    if (_form.limitBad) {
      setState(() => _limitBad = true);
      return;
    }
    Navigator.of(context).pop(_form.draft());
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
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
      children: [
        PeriodicSettingsFields(form: _form),
        if (_limitBad)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              words.trackerPeriodicLimitBad,
              key: const ValueKey('periodic-settings-limit-bad'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }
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
}) => showDialog<({DateTime next, String? reason})>(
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
