import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../agents/desk/command_line.dart';
import '../../agents/desk/run_book.dart';
import '../../agents/desk/run_journal.dart';
import '../../app/action_log.dart';
import '../../app/app_controller.dart';
import '../../app/formatting.dart';
import '../../core/model/helper_setting.dart';
import '../../core/model/settings.dart';
import '../../core/native/native_control.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/window_measure.dart';
import '../desktop_controls.dart';

/// What the body of the «Agent requests» card holds: the policy for pictures
/// of the window and whether macOS lets Saqlume take them, the policy for
/// commands, and the journal of the commands agents asked the window to run.
///
/// The settings are written the way every other card writes them: the whole
/// object goes to the helper, and what the next snapshot says is what shows.
/// The journal is the window's own — [AppController.runs] — and the card
/// follows it, so a run that ends while the page is open changes its row.
final class AgentCommands extends StatelessWidget {
  const AgentCommands({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final settings = controller.settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Labelled(
          label: words.settingsAgentCapturePolicy,
          child: DesktopSegments<AgentRunPolicy>(
            key: const Key('setting-agent-capture-policy'),
            segments: [
              ButtonSegment(
                value: AgentRunPolicy.ask,
                label: Text(words.settingsAgentCapturePolicyAsk),
              ),
              ButtonSegment(
                value: AgentRunPolicy.allow,
                label: Text(words.settingsAgentCapturePolicyAllow),
              ),
              ButtonSegment(
                value: AgentRunPolicy.deny,
                label: Text(words.settingsAgentCapturePolicyDeny),
              ),
            ],
            selected: {settings.agentCapturePolicy},
            act: (v) => Act(
              OwnerAction.settingChange,
              what: ActOf.capturePolicy,
              to: v,
            ),
            onSelectionChanged: (selection) => controller.changeSetting(
              HelperSetting.agentPictures,
              selection.first,
            ),
          ),
        ),
        const SizedBox(height: 8),
        // Linux: a picture of the screen goes through the system's own
        // dialog (task 112), with no right to grant here.
        if (NativeControl.linux == null)
          _RecordingRight(controller: controller),
        const SizedBox(height: 12),
        _Labelled(
          label: words.settingsAgentPolicy,
          child: DesktopSegments<AgentRunPolicy>(
            key: const Key('setting-agent-run-policy'),
            segments: [
              ButtonSegment(
                value: AgentRunPolicy.ask,
                label: Text(words.settingsAgentPolicyAsk),
              ),
              ButtonSegment(
                value: AgentRunPolicy.allow,
                label: Text(words.settingsAgentPolicyAllow),
              ),
              ButtonSegment(
                value: AgentRunPolicy.deny,
                label: Text(words.settingsAgentPolicyDeny),
              ),
            ],
            selected: {settings.agentRunPolicy},
            act: (v) =>
                Act(OwnerAction.settingChange, what: ActOf.runPolicy, to: v),
            onSelectionChanged: (selection) => controller.changeSetting(
              HelperSetting.agentRuns,
              selection.first,
            ),
          ),
        ),
        const SizedBox(height: 12),
        _Labelled(
          label: words.settingsAgentJournal,
          child: _RunJournal(runs: controller.runs),
        ),
      ],
    );
  }
}

/// Whether macOS lets Saqlume record the screen, and «Grant» while it does
/// not: without the right no agent's picture can be taken, whatever the
/// policy above says.
///
/// Asked as the card comes up and each time the app comes back to the front:
/// the owner turns the switch in System Settings, not here. Nothing is said
/// until the host has answered.
class _RecordingRight extends StatefulWidget {
  const _RecordingRight({required this.controller});

  final AppController controller;

  @override
  State<_RecordingRight> createState() => _RecordingRightState();
}

class _RecordingRightState extends State<_RecordingRight> {
  bool? _allowed;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _ask);
    _ask();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    final allowed = await widget.controller.screenRecordingAllowed();
    if (mounted && allowed != _allowed) setState(() => _allowed = allowed);
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return switch (_allowed) {
      null => const SizedBox.shrink(),
      true => Text(words.settingsScreenRecordingGranted),
      false => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(child: Text(words.settingsScreenRecordingMissing)),
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: acted(
                  const Act(
                    OwnerAction.settingsPress,
                    what: ActOf.screenRecording,
                  ),
                  widget.controller.askForScreenRecording,
                ),
                child: Text(words.settingsScreenRecordingGrant),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            words.settingsScreenRecordingHint,
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    };
  }
}

class _Labelled extends StatelessWidget {
  const _Labelled({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 8),
      child,
    ],
  );
}

/// The runs the journal holds, newest first.
///
/// Where the window keeps no run book (the app's own tests) the journal is the
/// empty one: there is nothing to list and nothing to listen to.
class _RunJournal extends StatelessWidget {
  const _RunJournal({required this.runs});

  final RunBook? runs;

  @override
  Widget build(BuildContext context) {
    final book = runs;
    if (book == null) return const _Rows(records: []);
    return ListenableBuilder(
      listenable: book,
      builder: (context, _) => _Rows(records: book.records, book: book),
    );
  }
}

class _Rows extends StatelessWidget {
  const _Rows({required this.records, this.book});

  final List<RunRecord> records;
  final RunBook? book;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    if (records.isEmpty) {
      return Text(
        words.settingsAgentJournalEmpty,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
    }
    // By the time asked rather than by the order the journal keeps: the page
    // promises newest first, and the journal's order is its own business.
    // Runs asked at the same moment keep the journal's order: `sort` is not
    // stable, and past a short list it shuffles them.
    final newestFirst = [...records.indexed]
      ..sort((a, b) {
        final byTime = b.$2.askedAt.compareTo(a.$2.askedAt);
        return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
      });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (_, record) in newestFirst)
          _RunRow(
            record: record,
            onStop: switch ((book, record.status)) {
              (final book?, RunStatus.running) => () => unawaited(
                book.stop(record.runId),
              ),
              _ => null,
            },
          ),
      ],
    );
  }
}

class _RunRow extends StatelessWidget {
  const _RunRow({required this.record, this.onStop});

  final RunRecord record;

  /// Ends the run while it goes: the owner's own stop, beside the agent's.
  /// The owner's word of 2026-11-01: a text button under the status, with no
  /// question asked.
  final VoidCallback? onStop;

  /// The session as the owner knows it: by its name, and by its folder when it
  /// has none, as the plaque names it. The id is the last resort, for a run
  /// whose session the snapshot never described. Nothing in it is left
  /// invisible, as on the plaque.
  String get _session =>
      visibleText(record.sessionName ?? record.sessionCwd ?? record.sessionId);

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    // As the plaque wrote it: the words quoted, nothing left invisible.
    final command = commandLine(record.argv);
    return Padding(
      key: Key('agent-run-${record.runId}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(formatDayAndTime(words, record.askedAt), style: quiet),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_session, style: theme.textTheme.bodyMedium),
                Tooltip(
                  message: command,
                  child: Text(
                    command,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: quiet,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          // Bounded, so a long status in some language wraps rather than
          // squeezing the command to nothing on a narrow page.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: WindowMeasure.of(context)(_statusWidth),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  _status(words, record.status),
                  textAlign: TextAlign.end,
                  style: quiet,
                ),
                if (record.exitCode case final code?)
                  Text(
                    words.runExitCode(code),
                    textAlign: TextAlign.end,
                    style: quiet,
                  ),
                if (onStop case final stop?)
                  TextButton(
                    key: Key('agent-run-stop-${record.runId}'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: Size.zero,
                    ),
                    onPressed: acted(
                      const Act(
                        OwnerAction.loadPress,
                        place: ActOf.settings,
                        what: ActOf.stop,
                      ),
                      stop,
                    ),
                    child: Text(words.runStop),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The most a run's status may take of its row. The widest word today,
/// «Не запустился», is 86 pt in the system font at 12: every status fits
/// on one line, and a longer one wraps.
const _statusWidth = 120.0;

/// The status in the catalogue's words, never the name the wire gives it.
String _status(AppLocalizations words, RunStatus status) => switch (status) {
  RunStatus.awaitingOwner => words.runStatusAwaitingOwner,
  RunStatus.running => words.runStatusRunning,
  RunStatus.exited => words.runStatusExited,
  RunStatus.denied => words.runStatusDenied,
  RunStatus.withdrawn => words.runStatusWithdrawn,
  RunStatus.stopped => words.runStatusStopped,
  RunStatus.lost => words.runStatusLost,
  RunStatus.spawnFailed => words.runStatusSpawnFailed,
};
