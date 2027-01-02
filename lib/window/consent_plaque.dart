import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart' show SystemSound, SystemSoundType;
import 'package:material_ui/material_ui.dart';

import '../agents/desk/capture_book.dart';
import '../agents/desk/command_line.dart';
import '../agents/desk/privacy_prompt.dart';
import '../agents/desk/run_journal.dart';
import '../agents/desk/screen_capture.dart';
import '../app/formatting.dart' show formatDecimal, vendorLabel;
import '../core/model/setting_ask.dart';
import '../core/model/settings.dart';
import '../core/platform/platform_keys.dart' show keysAreLinux;
import '../l10n/app_localizations.dart';

/// The owner's question about a command an agent asked the window to run, or
/// a picture of the window an agent asked for: who asks, what, where and
/// why, and the owner's two answers — three for a session's picture, which
/// can be allowed for the rest of the session. Or a change of a setting only
/// the owner allows ([ConsentLines.ofSetting]). Or no question: what macOS
/// asks in Saqlume's name, for which command of which session, with one
/// button that puts it away ([ConsentLines.ofPrivacy]).
///
/// Of the window's own, not a system banner: a banner is easy to miss, and
/// this stays until it is answered. Its answers never hold the keyboard —
/// the owner is typing into a console beside it, and no key of his may
/// answer for him — so there is no default button: Return and Space reach
/// whatever had the focus before. Only the command takes the keyboard, once
/// a press of his selects it, so that ⌘C copies it: the owner's check of
/// 2026-11-04 found ⌘C going to the console. A press anywhere but the tick,
/// the buttons and the command (which can be selected) opens the session,
/// where the agent has
/// said what it wants and why, as a press on its row does. `docs/records/2026-10-19-agent-capabilities-design.md`,
/// «Плашка запроса».
class ConsentPlaque extends StatelessWidget {
  const ConsentPlaque({
    super.key,
    required this.lines,
    required this.requestKey,
    required this.onAnswer,
    required this.onOpen,
    this.inSight,
    this.armDelay = defaultConsentArmDelay,
  });

  /// What the plaque says: see [ConsentLines].
  final ConsentLines lines;

  /// Whose request it is (`ConsentRequest.key`): a plaque that comes to show
  /// another request arms its buttons again.
  final String requestKey;

  /// How long the buttons wait, after the plaque appears, before a press
  /// answers. Final review M4.
  final Duration armDelay;

  /// How many lines of the command stand before the rest scrolls.
  static const commandLines = 6;

  /// [remember] is the tick: the answer for every session, which the setting
  /// is to keep. [forSession] is «Allow this session» ([ConsentLines.allowSession]).
  final void Function(bool allow, bool remember, {bool forSession}) onAnswer;

  /// Null when there is no session to open.
  final VoidCallback? onOpen;

  /// Whether the window is in the owner's sight; always, when none is
  /// handed in. The buttons arm only while it is: a plaque that came while
  /// the window was hidden waits [armDelay] once the window is back, and a
  /// press that brings the window forward answers nothing. Final review N7.
  final ValueListenable<bool>? inSight;

  @override
  Widget build(BuildContext context) => _Plaque(this);
}

class _Plaque extends StatefulWidget {
  const _Plaque(this.plaque);

  final ConsentPlaque plaque;

  @override
  State<_Plaque> createState() => _PlaqueState();
}

class _PlaqueState extends State<_Plaque> {
  var _hovered = false;
  var _remember = false;

  /// Whether a press on a button answers yet: not until
  /// [ConsentPlaque.armDelay] after the plaque appears, its session changes
  /// or the window comes back into sight. It pushes the centre down as it
  /// comes, and a click meant for what stood there must not land on «Allow».
  var _armed = false;
  Timer? _arming;

  @override
  void initState() {
    super.initState();
    widget.plaque.inSight?.addListener(_arm);
    _arm();
  }

  @override
  void didUpdateWidget(_Plaque old) {
    super.didUpdateWidget(old);
    if (old.plaque.inSight != widget.plaque.inSight) {
      old.plaque.inSight?.removeListener(_arm);
      widget.plaque.inSight?.addListener(_arm);
      _arm();
    } else if (old.plaque.requestKey != widget.plaque.requestKey) {
      _arm();
    }
  }

  @override
  void dispose() {
    widget.plaque.inSight?.removeListener(_arm);
    _arming?.cancel();
    super.dispose();
  }

  /// Disarms, and arms again [ConsentPlaque.armDelay] on if the window is in
  /// sight; out of it, the plaque waits for the window to come back.
  void _arm() {
    _armed = false;
    _arming?.cancel();
    _arming = null;
    if (widget.plaque.inSight?.value ?? true) {
      _arming = Timer(widget.plaque.armDelay, () => _armed = true);
    }
  }

  /// A press before the plaque is armed answers nothing and says so by the
  /// error sound: the owner's choice of 2026-11-03.
  void _answer(bool allow, {bool forSession = false}) {
    if (!_armed) {
      unawaited(SystemSound.play(SystemSoundType.alert));
      return;
    }
    widget.plaque.onAnswer(allow, _remember, forSession: forSession);
  }

  void _hover(bool hovered) {
    if (_hovered != hovered) setState(() => _hovered = hovered);
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final plaque = widget.plaque;
    final background = scheme.secondaryContainer;
    final foreground = scheme.onSecondaryContainer;
    final lines = plaque.lines;
    final body = theme.textTheme.bodyMedium?.copyWith(color: foreground);
    final open = plaque.onOpen;
    final ground = MouseRegion(
      cursor: open == null ? MouseCursor.defer : SystemMouseCursors.click,
      onEnter: (_) => _hover(open != null),
      onExit: (_) => _hover(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: open,
        child: Material(
          key: const Key('consent-plaque-ground'),
          color: _hovered
              ? Color.alphaBlend(foreground.withValues(alpha: 0.08), background)
              : background,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
            child: DefaultTextStyle.merge(
              style: body,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          lines.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (lines.waiting case final waiting?)
                        Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: Text(
                            waiting,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: foreground,
                            ),
                          ),
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 0, 4),
                    child: _WholeCommand(lines.command, style: body),
                  ),
                  Text(
                    lines.reason,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontStyle: FontStyle.italic),
                  ),
                  if (lines.note case final note?)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        note,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: foreground,
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                  // No key of the owner's reaches an answer: see the class.
                  ExcludeFocus(child: _answering(words, foreground)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (open == null) return ground;
    return Tooltip(message: words.consentOpenSession, child: ground);
  }

  /// The answers and the tick, as many as the plaque has.
  Widget _answering(AppLocalizations words, Color foreground) {
    final lines = widget.plaque.lines;
    final answers = [
      OutlinedButton(
        onPressed: () => _answer(false),
        style: OutlinedButton.styleFrom(foregroundColor: foreground),
        child: Text(lines.deny),
      ),
      if (lines.allow case final allow?)
        FilledButton(onPressed: () => _answer(true), child: Text(allow)),
    ];
    if (lines.allowSession case final allowSession?) {
      // Three buttons and the tick do not fit one line of the narrowest
      // centre: the tick stands above them.
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _remembering(words, foreground),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 4,
              children: [
                ...answers,
                FilledButton(
                  onPressed: () => _answer(true, forSession: true),
                  child: Text(allowSession),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        if (lines.remembers) ...[
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: _remembering(words, foreground),
            ),
          ),
          const SizedBox(width: 12),
        ],
        ...answers.expand((button) => [const SizedBox(width: 8), button]),
      ],
    );
  }

  /// The tick and its words, pressed as one: a press on the words is not a
  /// press on the plaque.
  Widget _remembering(AppLocalizations words, Color foreground) {
    void flip() => setState(() => _remember = !_remember);
    return GestureDetector(
      onTap: flip,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Checkbox(
            value: _remember,
            onChanged: (_) => flip(),
            visualDensity: VisualDensity.compact,
          ),
          Flexible(
            child: Text(
              words.consentRemember,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// The command the owner is asked to allow, all of it: never cut off with an
/// ellipsis, since the part that matters can be the part cut off — a long
/// `sh -c` word that reads harmless for three lines. Up to
/// [ConsentPlaque.commandLines] lines it stands as it is (fewer in a window
/// at its smallest, three at least); a longer one scrolls inside that height, and its text can be selected to be read or
/// copied. Final review I2.
///
/// A press on it selects rather than opening the session: a selection is
/// what a press on text that can be selected does.
class _WholeCommand extends StatefulWidget {
  const _WholeCommand(this.command, {required this.style});

  final String command;
  final TextStyle? style;

  @override
  State<_WholeCommand> createState() => _WholeCommandState();
}

class _WholeCommandState extends State<_WholeCommand> {
  /// The scrollbar's and the scroll view's own: on the Mac a scroll view
  /// does not take the window's primary controller, and a scrollbar left to
  /// find one would drag a controller nothing scrolls.
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final weight = (widget.style ?? const TextStyle()).copyWith(
      fontWeight: FontWeight.w600,
    );
    final line = TextPainter(
      text: TextSpan(text: 'Xy', style: weight),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    // Six lines, but never more than 15% of a small window's height:
    // at the window's smallest the page beneath keeps most of it.
    final height = math.max(
      line.height * 3,
      math.min(
        line.height * ConsentPlaque.commandLines,
        MediaQuery.sizeOf(context).height * 0.15,
      ),
    );
    line.dispose();
    return ConstrainedBox(
      key: const Key('consent-plaque-command'),
      constraints: BoxConstraints(maxHeight: height),
      child: Scrollbar(
        controller: _scroll,
        child: SingleChildScrollView(
          controller: _scroll,
          child: SelectionArea(child: Text(widget.command, style: weight)),
        ),
      ),
    );
  }
}

/// The lines of a plaque for one request, in the owner's words: what the
/// window's plaque draws, and what the panel in a corner of the screen says
/// while the window is hidden. Made in one place, so the two never say it
/// differently.
@immutable
final class ConsentLines {
  ConsentLines.of(
    AppLocalizations words, {
    required RunRecord ask,
    required int waiting,
    required int alsoAsked,
  }) : title = switch ((ask.sessionName, ask.sessionCwd)) {
         (final name?, final folder?) => words.consentAskNamedIn(
           visibleText(name),
           visibleText(folder),
         ),
         (final name?, null) => words.consentAskNamed(visibleText(name)),
         (null, final folder?) => words.consentAskIn(visibleText(folder)),
         (null, null) => words.consentAsk,
       },
       command = commandLine(ask.argv),
       reason = words.consentReason(visibleText(ask.reason)),
       tooLong = words.consentCommandTooLong,
       waiting = waiting > 0 ? words.consentWaiting(waiting) : null,
       note = alsoAsked > 0 ? words.consentAlsoAsked(alsoAsked) : null,
       allowSession = null,
       deny = words.consentDeny,
       allow = words.consentAllow,
       remembers = true;

  /// A picture asked for: what it is of stands where a run's command does,
  /// and what it is for where the agent's reason does. A capture names no
  /// command, so nothing is too long to show. One that cannot be taken, with
  /// no right to record the screen, has nothing to allow: no tick, «Close»
  /// and «Open Settings».
  ConsentLines.ofCapture(
    AppLocalizations words, {
    required CaptureAsk ask,
    required int waiting,
  }) : title = switch (ask.caller) {
         CaptureOutsider() => words.consentCallerOutside,
         CaptureSession(:final name?, :final cwd?) =>
           words.consentCaptureAskNamedIn(visibleText(name), visibleText(cwd)),
         CaptureSession(:final name?) => words.consentCaptureAskNamed(
           visibleText(name),
         ),
         CaptureSession(:final cwd?) => words.consentCaptureAskIn(
           visibleText(cwd),
         ),
         CaptureSession() => words.consentCaptureAsk,
       },
       command = switch (ask.subject) {
         ScreenSubject() => words.consentCaptureScreen,
         WindowSubject(:final app, :final title?) ||
         SoughtWindow(
           :final app,
           :final title?,
         ) => words.consentCaptureAppWindowTitled(
           visibleText(app),
           visibleText(title),
         ),
         WindowSubject(:final app) || SoughtWindow(:final app) =>
           words.consentCaptureAppWindow(visibleText(app)),
       },
       reason = ask.recordingMissing
           ? words.consentCaptureNoRecording
           : words.consentCaptureReason,
       tooLong = words.consentCommandTooLong,
       waiting = waiting > 0 ? words.consentWaiting(waiting) : null,
       note = null,
       allowSession = ask.caller is CaptureSession && !ask.recordingMissing
           ? words.consentAllowSession
           : null,
       deny = ask.recordingMissing ? words.consentClose : words.consentDeny,
       allow = ask.recordingMissing
           ? words.consentOpenSettings
           : words.consentAllow,
       remembers = !ask.recordingMissing;

  /// A prompt macOS shows in Saqlume's name: what it asks for stands in the
  /// title, the command that made it ask where a run's command does, and
  /// whose command it is where an agent's reason does. Nothing is asked of
  /// the owner here — macOS's prompt takes the answer — so there is no tick
  /// and one button, which puts the plaque away.
  ConsentLines.ofPrivacy(
    AppLocalizations words, {
    required PrivacyPrompt ask,
    required int waiting,
  }) : title = words.privacyPromptTitle(ask.what(words)),
       command = ask.shownCommand,
       reason = switch ((ask.sessionId, ask.sessionName, ask.sessionCwd)) {
         (null, _, _) => words.privacyPromptNoSession,
         (_, final name?, final folder?) => words.privacyPromptSessionNamedIn(
           visibleText(name),
           visibleText(folder),
         ),
         (_, final name?, null) => words.privacyPromptSessionNamed(
           visibleText(name),
         ),
         (_, null, final folder?) => words.privacyPromptSessionIn(
           visibleText(folder),
         ),
         (_, null, null) => switch (ask.vendor) {
           final vendor? => words.privacyPromptSessionOf(
             vendorLabel(words, vendor),
           ),
           null => words.privacyPromptSession,
         },
       },
       tooLong = words.consentCommandTooLong,
       waiting = waiting > 0 ? words.consentWaiting(waiting) : null,
       note = null,
       allowSession = null,
       deny = words.privacyPromptGotIt,
       allow = null,
       remembers = false;

  /// A change of a setting under the owner's lock: what is and what will be
  /// stand where a run's command does, and under the reason what it leads to.
  ConsentLines.ofSetting(
    AppLocalizations words, {
    required SettingAsk ask,
    required int waiting,
  }) : title = switch ((ask.sessionId, ask.sessionName, ask.sessionCwd)) {
         (null, _, _) => words.consentSettingFile,
         (_, final name?, final folder?) => words.consentSettingAskNamedIn(
           visibleText(name),
           visibleText(folder),
         ),
         (_, final name?, null) => words.consentSettingAskNamed(
           visibleText(name),
         ),
         (_, null, final folder?) => words.consentSettingAskIn(
           visibleText(folder),
         ),
         (_, null, null) => words.consentSettingAsk,
       },
       command = _settingMoves(words, ask.change),
       reason = switch (ask.why) {
         final why? => words.consentReason(visibleText(why)),
         null when ask.sessionId == null => words.consentSettingFileReason,
         null => '',
       },
       tooLong = words.consentCommandTooLong,
       waiting = waiting > 0 ? words.consentWaiting(waiting) : null,
       note = _settingLeadsTo(words, ask.change),
       allowSession = null,
       deny = words.consentSettingKeep,
       allow = words.consentSettingChange,
       remembers = false;

  /// Who asks, and from which folder, as far as the snapshot can say.
  final String title;
  final String command;

  /// The agent's reason, in quotes, with what draws as nothing made visible.
  final String reason;

  /// What the panel in the corner says in place of «Allow» when the command
  /// is longer than it can show: open the window to read it whole.
  final String tooLong;

  /// «2 more»: the other sessions waiting, or nothing when none does.
  final String? waiting;

  /// The small line under the reason: that one answer decides more commands
  /// of this session, or what the setting asked for leads to.
  final String? note;

  /// The third button, «Allow this session», on a picture a session asks
  /// for; nothing on a run, whose answer covers its session already, and on
  /// a program outside every session.
  final String? allowSession;

  @override
  bool operator ==(Object other) =>
      other is ConsentLines && other._said == _said;

  @override
  int get hashCode => _said.hashCode;

  Object get _said => (
    title: title,
    command: command,
    reason: reason,
    tooLong: tooLong,
    waiting: waiting,
    note: note,
    allowSession: allowSession,
    deny: deny,
    allow: allow,
    remembers: remembers,
  );

  /// «Deny», or the button that puts away a plaque that asks nothing.
  final String deny;

  /// «Allow»; nothing on a plaque that asks nothing.
  final String? allow;

  /// Whether the plaque has the tick: the answer for every session.
  final bool remembers;
}

/// The setting by its name on the Settings page, the value in force and the
/// one asked for.
String _settingMoves(AppLocalizations words, LockedChange change) {
  String runs(AgentRunPolicy policy) => switch (policy) {
    AgentRunPolicy.ask => words.settingsAgentPolicyAsk,
    AgentRunPolicy.allow => words.settingsAgentPolicyAllow,
    AgentRunPolicy.deny => words.settingsAgentPolicyDeny,
  };
  String pictures(AgentRunPolicy policy) => switch (policy) {
    AgentRunPolicy.ask => words.settingsAgentCapturePolicyAsk,
    AgentRunPolicy.allow => words.settingsAgentCapturePolicyAllow,
    AgentRunPolicy.deny => words.settingsAgentCapturePolicyDeny,
  };
  String watched(bool on) =>
      on ? words.consentMonitoringOn : words.consentMonitoringOff;
  String delay(Duration delay) => words.consentArmDelaySeconds(
    formatDecimal(delay.inMilliseconds / 1000, digits: 3),
  );
  final (name, now, asked) = switch (change) {
    AgentRunsChange(:final now, :final asked) => (
      words.settingsAgentPolicy,
      runs(now),
      runs(asked),
    ),
    AgentPicturesChange(:final now, :final asked) => (
      words.settingsAgentCapturePolicy,
      pictures(now),
      pictures(asked),
    ),
    DeferPolicyChange(:final now, :final asked) => (
      words.settingsDeferTitle,
      words.deferPolicyName(now.name),
      words.deferPolicyName(asked.name),
    ),
    MonitoringChange(:final now, :final asked) => (
      words.settingsMonitoringTitle,
      watched(now),
      watched(asked),
    ),
    ArmDelayChange(:final now, :final asked) => (
      words.consentArmDelay,
      delay(now),
      delay(asked),
    ),
  };
  // A value of the page starts a line there and follows a colon here.
  String low(String value) => value[0].toLowerCase() + value.substring(1);
  return words.consentSettingMoves(name, low(now), low(asked));
}

/// What the owner's «Change» leads to.
String _settingLeadsTo(
  AppLocalizations words,
  LockedChange change,
) => switch (change) {
  AgentRunsChange() when keysAreLinux => words.consentRunsLinux,
  AgentRunsChange(asked: AgentRunPolicy.allow) => words.consentRunsAllow,
  AgentRunsChange(asked: AgentRunPolicy.deny) => words.consentRunsDeny,
  AgentRunsChange(asked: AgentRunPolicy.ask) => words.consentRunsAsk,
  AgentPicturesChange(asked: AgentRunPolicy.allow) =>
    keysAreLinux ? words.consentPicturesAllowLinux : words.consentPicturesAllow,
  AgentPicturesChange(asked: AgentRunPolicy.deny) => words.consentPicturesDeny,
  // «Always deny» has taken back what sessions were allowed, «Always
  // allow» has not (`CaptureBook.followPolicy`).
  AgentPicturesChange(now: AgentRunPolicy.allow) =>
    words.consentPicturesAskAgain,
  AgentPicturesChange() => words.consentPicturesAsk,
  DeferPolicyChange(:final asked) => words.consentDefer(asked.name),
  MonitoringChange() => words.consentMonitoringLost,
  ArmDelayChange() => words.consentArmDelayGuards,
};
