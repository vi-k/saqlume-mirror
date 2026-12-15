import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../app/formatting.dart';
import '../console/console_launch.dart';
import '../core/model/agent_session.dart';
import '../dashboard/desktop_controls.dart';
import '../l10n/app_localizations.dart';
import '../tracker/tracker_model.dart';
import 'launch_login.dart';

/// What the dialog asks about: [folder] as shown (`~/…`), the [agents] to
/// choose from (empty: no row, [agent] is the agent) and the one chosen
/// beforehand, the [logins] to choose from (empty: no row, [preselected] is
/// the login), the login chosen beforehand, and the name it starts with,
/// selected whole. A start from the tracker adds [subject], the title of the
/// release, epic or task ([kind]) the session is for, which the heading
/// tells, and
/// a [mode] the dialog offers to choose, `interactive` or `auto`, the one
/// given chosen beforehand; null: no mode row. [untrusted]: Claude Code does
/// not trust [folder], and the dialog says so under it while claude is
/// chosen; [trust] writes Claude Code's trust of it on the owner's press,
/// true once it is written, and null is a folder no press can trust, the
/// home.
final class NewSessionAsk {
  const NewSessionAsk({
    required this.folder,
    this.agents = const [],
    this.agent = AgentVendor.claude,
    required this.logins,
    required this.preselected,
    required this.name,
    this.subject,
    this.mode,
    this.kind = TrackerCycleKind.task,
    this.untrusted = false,
    this.trust,
  });
  final String folder;
  final List<AgentVendor> agents;
  final AgentVendor agent;
  final List<LaunchLogin> logins;
  final LaunchLogin? preselected;
  final String name;
  final String? subject;
  final TrackerMode? mode;
  final TrackerCycleKind kind;
  final bool untrusted;
  final Future<bool> Function()? trust;
}

/// Where «Trust this folder» of the new session dialog stands.
enum _Trust { asked, writing, failed, written }

/// [login] is null for codex, which has none. [mode] is null unless the ask
/// had one.
final class NewSessionChoice {
  const NewSessionChoice({
    this.agent = AgentVendor.claude,
    required this.login,
    required this.name,
    this.mode,
  });
  final AgentVendor agent;
  final LaunchLogin? login;
  final String name;
  final TrackerMode? mode;
}

/// The new session dialog over the window: the folder, an agent and a login
/// of [ask]'s and a name. Null: «Cancel», Esc or a click beside it. Codex is
/// asked no login: it has one, the owner's.
///
/// A login chosen beforehand that is not among [NewSessionAsk.logins] is
/// not chosen: a session would start under a login the row does not show.
Future<NewSessionChoice?> showNewSessionDialog(
  BuildContext context,
  NewSessionAsk ask,
) => showAppDialog<NewSessionChoice>(
  dialog: ActOf.newSession,
  answered: (choice) =>
      Act(OwnerAction.sessionStart, what: choice.agent, to: choice.mode),
  context: context,
  builder: (context) => _NewSessionDialog(ask: ask),
);

class _NewSessionDialog extends StatefulWidget {
  const _NewSessionDialog({required this.ask});

  final NewSessionAsk ask;

  @override
  State<_NewSessionDialog> createState() => _NewSessionDialogState();
}

class _NewSessionDialogState extends State<_NewSessionDialog> {
  /// The body's width, the row of logins' too: the dialog asks its body
  /// how big it would be, which a row that waits for its width cannot say.
  static const _width = 420.0;

  late final _name = TextEditingController(text: widget.ask.name)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.ask.name.length,
    );
  final _nameFocus = FocusNode();

  late var _agent = widget.ask.agent;
  var _trust = _Trust.asked;
  late var _mode = widget.ask.mode;

  late LaunchLogin? _login =
      widget.ask.logins.isEmpty ||
          widget.ask.logins.contains(widget.ask.preselected)
      ? widget.ask.preselected
      : null;

  @override
  void dispose() {
    _name.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  bool get _codex => _agent == AgentVendor.codex;

  /// The name as it goes to `claude` or to codex's `/rename`, or null while
  /// «Start» waits.
  String? get _ready {
    final name = _name.text.trim();
    return (_codex || _login != null) && isSessionName(name) ? name : null;
  }

  void _start() {
    final name = _ready;
    if (name == null) return;
    Navigator.of(context).pop(
      NewSessionChoice(
        agent: _agent,
        login: _codex ? null : _login,
        name: name,
        mode: _mode,
      ),
    );
  }

  /// «Trust this folder»: the warning gives way to a word that it is done,
  /// or stays with a word that it is not.
  Future<void> _trustFolder(Future<bool> Function() trust) async {
    // A second press before the frame that disables the button: one write.
    if (_trust == _Trust.writing) return;
    setState(() => _trust = _Trust.writing);
    _nameFocus.requestFocus();
    var written = false;
    try {
      written = await trust();
    } on Exception {
      // Failed: told below.
    } on Object catch (error, stack) {
      // A bug, not a failure: said where errors are, and the button is left
      // to press again all the same.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'saqlume',
          context: ErrorDescription('while trusting a folder for Claude Code'),
        ),
      );
    }
    // Closed while it wrote: the write stands, nobody is left to tell.
    if (!mounted) return;
    setState(() => _trust = written ? _Trust.written : _Trust.failed);
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final agents = widget.ask.agents;
    final logins = _codex ? const <LaunchLogin>[] : widget.ask.logins;
    final label = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return AppDialog(
      title: switch (widget.ask.subject) {
        null => words.newSessionTitle,
        final subject => switch (widget.ask.kind) {
          TrackerCycleKind.release => words.newSessionTitleForRelease(subject),
          TrackerCycleKind.epic => words.newSessionTitleForEpic(subject),
          TrackerCycleKind.task => words.newSessionTitleForTask(subject),
        },
      },
      actions: [
        TextButton(
          key: const Key('new-session-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.newSessionCancel),
        ),
        FilledButton(
          key: const Key('new-session-start'),
          onPressed: _ready == null ? null : _start,
          child: Text(words.newSessionStart),
        ),
      ],
      children: [
        SizedBox(
          width: _width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(words.newSessionFolder, style: label),
              const SizedBox(height: 2),
              Text(widget.ask.folder, key: const Key('new-session-folder')),
              // Claude Code 2.1.341 and later asks in the launch's console
              // whether to trust the folder before the session starts; before
              // it, the session started and would not wake once unloaded
              // (the owner's ne-pishu-kod, 2026-11-30).
              if (widget.ask.untrusted && _agent == AgentVendor.claude)
                if (_trust == _Trust.written) ...[
                  const SizedBox(height: 4),
                  Text(
                    words.newSessionTrusted,
                    key: const Key('new-session-trusted'),
                    style: label,
                  ),
                ] else ...[
                  const SizedBox(height: 4),
                  Text(
                    widget.ask.trust == null
                        ? words.newSessionUntrustedHome
                        : words.newSessionUntrusted,
                    key: const Key('new-session-untrusted'),
                    style: label?.copyWith(color: theme.colorScheme.error),
                  ),
                  // The owner's word of 2026-12-08 (#206): running `claude`
                  // in each new folder by hand is slow.
                  if (widget.ask.trust case final trust?) ...[
                    const SizedBox(height: 4),
                    OutlinedButton(
                      key: const Key('new-session-trust'),
                      onPressed: acted(
                        const Act(
                          OwnerAction.settingsPress,
                          place: ActOf.newSession,
                          what: ActOf.trust,
                        ),
                        _trust == _Trust.writing
                            ? null
                            : () => _trustFolder(trust),
                      ),
                      child: Text(words.newSessionTrust),
                    ),
                    if (_trust == _Trust.failed) ...[
                      const SizedBox(height: 4),
                      Text(
                        words.newSessionTrustFailed,
                        key: const Key('new-session-trust-failed'),
                        style: label?.copyWith(color: theme.colorScheme.error),
                      ),
                    ],
                  ],
                ],
              if (agents.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(words.newSessionAgent, style: label),
                const SizedBox(height: 4),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DesktopSegments<AgentVendor>(
                    width: _width,
                    segments: [
                      for (final agent in agents)
                        ButtonSegment(
                          value: agent,
                          label: Text(
                            vendorLabel(words, agent),
                            key: Key('new-session-agent-${agent.name}'),
                          ),
                        ),
                    ],
                    selected: {_agent},
                    act: null,
                    onSelectionChanged: (selection) {
                      setState(() => _agent = selection.single);
                      _nameFocus.requestFocus();
                    },
                  ),
                ),
              ],
              if (logins.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(words.newSessionLogin, style: label),
                const SizedBox(height: 4),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DesktopSegments<String>(
                    width: _width,
                    segments: [
                      for (final login in logins)
                        ButtonSegment(
                          value: login.key,
                          label: Text(
                            login.isShared
                                ? words.loginShared
                                : login.word ?? login.key,
                            key: Key('new-session-login-${login.key}'),
                          ),
                        ),
                    ],
                    selected: {?_login?.key},
                    act: null,
                    onSelectionChanged: (selection) {
                      setState(
                        () => _login = logins.firstWhere(
                          (login) => login.key == selection.single,
                        ),
                      );
                      // A click on the row takes the field's focus, and
                      // Enter would start nothing.
                      _nameFocus.requestFocus();
                    },
                  ),
                ),
              ],
              if (_mode case final mode?) ...[
                const SizedBox(height: 12),
                Text(words.newSessionMode, style: label),
                const SizedBox(height: 4),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DesktopSegments<TrackerMode>(
                    width: _width,
                    segments: [
                      ButtonSegment(
                        value: TrackerMode.interactive,
                        label: Text(
                          words.newSessionModeInteractive,
                          key: const Key('new-session-mode-interactive'),
                        ),
                      ),
                      ButtonSegment(
                        value: TrackerMode.auto,
                        label: Text(
                          words.newSessionModeAuto,
                          key: const Key('new-session-mode-auto'),
                        ),
                      ),
                    ],
                    selected: {mode},
                    act: null,
                    onSelectionChanged: (selection) {
                      setState(() => _mode = selection.single);
                      _nameFocus.requestFocus();
                    },
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  mode == TrackerMode.auto
                      ? words.newSessionModeAutoHint
                      : words.newSessionModeInteractiveHint,
                  key: const Key('new-session-mode-hint'),
                  style: label,
                ),
              ],
              const SizedBox(height: 16),
              TextField(
                key: const Key('new-session-name'),
                controller: _name,
                focusNode: _nameFocus,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: words.newSessionName,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
                // Enter while «Start» waits keeps the field: the owner is
                // still typing the name.
                onEditingComplete: () {},
                onSubmitted: (_) => _start(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
