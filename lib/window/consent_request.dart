import 'dart:async';

import '../agents/desk/capture_book.dart';
import '../agents/desk/consent.dart';
import '../agents/desk/privacy_prompt.dart';
import '../agents/desk/run_book.dart';
import '../agents/desk/run_journal.dart';
import '../app/action_log.dart';
import '../app/app_controller.dart';
import '../core/model/helper_setting.dart';
import '../core/model/setting_ask.dart';
import '../core/model/settings.dart';
import '../core/native/native_control.dart';
import '../l10n/app_localizations.dart';
import '../panel/compact_panel.dart' show openSession;
import '../panel/panel_host.dart';
import 'consent_plaque.dart';

/// The request the plaque shows, one at a time, of the runs, the pictures and
/// the changes of settings waiting for the owner: the window's plaque and the panel in a corner of
/// the screen both read it from here, so the two never show different
/// requests.
///
/// Every run of one session is one request: [RunBook.settle] decides them
/// together, so a session that asks twice does not stand in line twice. A
/// picture is a request of its own, one per caller ([CaptureBook]), and so is
/// a change of a setting ([AppController.settingAsks]). The
/// oldest request comes first, whichever kind it is; the others are a count
/// on the plaque, and the next of them comes up once this one is answered.
///
/// A prompt macOS shows in Saqlume's name goes before them all
/// ([PrivacyPromptBook]): it is on the screen now, the owner is about to
/// answer it, and the plaque says which command made macOS ask.
final class ConsentRequest {
  ConsentRequest._({
    required this.kind,
    required this.key,
    required this.waiting,
    this.run,
    this.capture,
    this.privacy,
    this.setting,
    this.alsoAsked = 0,
  });

  /// The request asked first, or nothing when nothing waits.
  static ConsentRequest? of({
    List<PrivacyPrompt> privacy = const [],
    List<RunRecord> runs = const [],
    List<CaptureAsk> captures = const [],
    List<SettingAsk> settings = const [],
    int moreSettings = 0,
  }) {
    final firstRuns = <String, RunRecord>{};
    for (final record in runs) {
      firstRuns.putIfAbsent(record.sessionId, () => record);
    }
    // The oldest of all; a run before a picture asked the same moment.
    RunRecord? run;
    CaptureAsk? capture;
    SettingAsk? setting;
    DateTime? oldest;
    for (final record in firstRuns.values) {
      if (oldest == null || record.askedAt.isBefore(oldest)) {
        (run, oldest) = (record, record.askedAt);
      }
    }
    for (final ask in captures) {
      if (oldest == null || ask.askedAt.isBefore(oldest)) {
        (run, capture, oldest) = (null, ask, ask.askedAt);
      }
    }
    for (final ask in settings) {
      if (oldest == null || ask.askedAt.isBefore(oldest)) {
        (run, capture, setting, oldest) = (null, null, ask, ask.askedAt);
      }
    }
    final waiting =
        privacy.length +
        firstRuns.length +
        captures.length +
        settings.length +
        moreSettings -
        1;
    if (privacy.firstOrNull case final prompt?) {
      return ConsentRequest._(
        kind: ConsentKind.privacy,
        key: '$_privacy${prompt.request}',
        privacy: prompt,
        waiting: waiting,
      );
    }
    if (capture != null) {
      return ConsentRequest._(
        kind: ConsentKind.capture,
        key: '$_capture${capture.key}',
        capture: capture,
        waiting: waiting,
      );
    }
    if (setting != null) {
      return ConsentRequest._(
        kind: ConsentKind.setting,
        key: '$_setting${setting.id}',
        setting: setting,
        waiting: waiting,
      );
    }
    if (run == null) return null;
    final sessionId = run.sessionId;
    return ConsentRequest._(
      kind: ConsentKind.run,
      key: sessionId,
      run: run,
      waiting: waiting,
      alsoAsked:
          runs.where((record) => record.sessionId == sessionId).length - 1,
    );
  }

  /// What a capture's key starts with: a run's is its session's id, and no
  /// session id starts so.
  static const _capture = 'capture:';

  /// What a prompt's key starts with, and [PrivacyPrompt.request] after it.
  static const _privacy = 'privacy:';

  /// What a setting's key starts with, and [SettingAsk.id] after it.
  static const _setting = 'setting:';

  final ConsentKind kind;

  /// Whose request it is, as the plaque and the panel in the corner send it
  /// back with the owner's answer: the session's id for a run,
  /// `capture:` and [CaptureAsk.key] for a picture.
  final String key;

  /// What the buttons wait anew for: another request, or the setting asked
  /// for having moved meanwhile, the plaque saying another «now».
  String get armKey => switch (setting) {
    final setting? => '$key ${setting.change}',
    null => key,
  };

  /// The oldest run its session waits with, for a run.
  final RunRecord? run;

  /// The picture asked for, for a capture.
  final CaptureAsk? capture;

  /// The prompt macOS shows, for a privacy prompt.
  final PrivacyPrompt? privacy;

  /// The change asked for, for a setting.
  final SettingAsk? setting;

  /// How many other requests wait after this one.
  final int waiting;

  /// How many more runs this same session waits with.
  final int alsoAsked;

  /// The session that asks, when one does: a program outside every session
  /// may ask for a picture, and run a command macOS asks about.
  String? get sessionId => switch (kind) {
    ConsentKind.run => run!.sessionId,
    ConsentKind.capture => _sessionOfKey(key),
    ConsentKind.privacy => privacy!.sessionId,
    ConsentKind.setting => setting!.sessionId,
  };

  /// Whether a press on the plaque leads anywhere: an edit of the settings
  /// file is nobody's session.
  bool get opens => kind != ConsentKind.setting || sessionId != null;

  ConsentLines lines(AppLocalizations words) => switch (kind) {
    ConsentKind.run => ConsentLines.of(
      words,
      ask: run!,
      waiting: waiting,
      alsoAsked: alsoAsked,
    ),
    ConsentKind.capture => ConsentLines.ofCapture(
      words,
      ask: capture!,
      waiting: waiting,
    ),
    ConsentKind.privacy => ConsentLines.ofPrivacy(
      words,
      ask: privacy!,
      waiting: waiting,
    ),
    ConsentKind.setting => ConsentLines.ofSetting(
      words,
      ask: setting!,
      waiting: waiting,
    ),
  };

  /// What the panel in the corner says while the window is hidden: the
  /// plaque's lines, its tick, its buttons and its tooltip. A plaque that
  /// asks nothing has its one button where «Deny» stands, and no «Allow».
  ConsentPanelText panelText(AppLocalizations words, {Duration? armDelay}) {
    final said = lines(words);
    return ConsentPanelText(
      sessionId: key,
      title: said.title,
      command: said.command,
      reason: said.reason,
      alsoAsked: said.note,
      waiting: said.waiting,
      remember: said.remembers ? words.consentRemember : null,
      deny: said.deny,
      allow: said.allow,
      allowSession: said.allowSession,
      tooltip: opens ? words.consentOpenSession : '',
      tooLong: said.tooLong,
      armDelay: armDelay,
    );
  }
}

/// The session a request's [key] names, or nothing for a program outside
/// every session. The session of a prompt or of a setting is not in its key:
/// see [_sessionOf].
String? _sessionOfKey(String key) {
  if (key.startsWith(ConsentRequest._privacy) ||
      key.startsWith(ConsentRequest._setting)) {
    return null;
  }
  if (!key.startsWith(ConsentRequest._capture)) return key;
  final caller = key.substring(ConsentRequest._capture.length);
  return caller.startsWith('session:')
      ? caller.substring('session:'.length)
      : null;
}

/// The request the plaque shows now, of everything waiting behind
/// [controller].
///
/// None before the first snapshot: until then the window does not know the
/// owner's policies, and a request it holds under the defaults may be one he
/// has answered for good. The snapshot settles it ([RunBook.followPolicy],
/// [CaptureBook.followPolicy]), and under «ask» the plaque comes up then. On
/// 2026-10-23 a picture asked two seconds after a restart flashed the plaque
/// under «always allow» for as long as the snapshot took.
ConsentRequest? consentRequestOf(AppController controller) =>
    controller.snapshot == null
    ? null
    : ConsentRequest.of(
        privacy: controller.privacyPrompts?.pending ?? const [],
        runs: controller.runs?.pending ?? const [],
        captures: controller.captures?.pending ?? const [],
        settings: controller.settingAsks,
        moreSettings: controller.settingAsksMore,
      );

/// The owner's answer to the request under [key], from the window's plaque or
/// from the panel in a corner of the screen: every run its session waits with
/// is started or denied, or the picture is taken or refused. [remember] is
/// the tick, and writes the answer into the setting for every session — the
/// run policy or the capture policy, by what was asked. [forSession] is
/// «Allow this session» on a picture: the session's next ones are taken
/// unasked ([CaptureBook.settle]); a run has no such button.
///
/// Only the request on the plaque is answered — the one the plaque and the
/// panel show now. The panel's press carries the request it showed, and can
/// come after the window replaced it: an answer to a request no longer
/// waiting would decide the next one before the owner had read it, and one
/// to a request that waits behind the shown one would answer a request he
/// has not seen. Final review M4.
void answerConsent(
  AppController controller,
  String key, {
  required bool allow,
  required bool remember,
  bool forSession = false,
  ActBy? by,
}) {
  final request = consentRequestOf(controller);
  if (request == null || request.key != key) return;
  act(
    Act(
      OwnerAction.consentAnswer,
      by: by,
      what: request.kind,
      to: remember
          ? ActOf.always
          : forSession
          ? ActOf.session
          : null,
      row: request.sessionId,
      on: allow,
    ),
  );
  final policy = allow ? AgentRunPolicy.allow : AgentRunPolicy.deny;
  switch (request.kind) {
    case ConsentKind.run:
      unawaited(controller.runs?.settle(request.run!.sessionId, allow: allow));
      if (!remember) return;
      unawaited(controller.changeSetting(HelperSetting.agentRuns, policy));
    case ConsentKind.capture when request.capture!.recordingMissing:
      // Nothing was asked: «Open Settings» leads to where the right is given.
      controller.captures?.settle(request.capture!.key, allow: false);
      if (allow) unawaited(controller.askForScreenRecording());
    case ConsentKind.privacy:
      // Nothing to allow: macOS's prompt takes the answer. The one button
      // puts the plaque away, the prompt still up or not.
      controller.privacyPrompts?.remove(request.privacy!.request);
    case ConsentKind.setting:
      unawaited(
        controller.answerSettingAsk(request.setting!.id, change: allow),
      );
    case ConsentKind.capture:
      final captures = controller.captures;
      captures?.settle(
        request.capture!.key,
        allow: allow,
        forSession: forSession,
      );
      if (!remember) return;
      // Every picture still waiting is decided by the word the owner just
      // gave for all of them, before the snapshot carrying it comes back.
      captures?.followPolicy(policy);
      unawaited(controller.changeSetting(HelperSetting.agentPictures, policy));
  }
}

/// A press on the plaque, or on the panel, outside its tick and buttons:
/// the session opens as a press on its row opens it, where the agent has
/// said what it wants and why. A program outside every session has none to
/// open.
///
/// The session as the snapshot has it now; one that has gone is withdrawn
/// with the next snapshot, and opens nothing until then.
void openConsentSession(
  AppController controller,
  PanelHost host,
  String key, {
  ActBy? by,
}) {
  final sessionId = _sessionOf(controller, key);
  if (sessionId == null) return;
  for (final session in controller.snapshot?.agents ?? const []) {
    if (session.id == sessionId) {
      act(Act(OwnerAction.consentOpen, by: by, session: session));
      unawaited(
        openSession(
          host,
          session,
          consoleTerminals: controller.consoleTerminals,
          windowTerminals: controller.windowTerminals,
        ),
      );
      return;
    }
  }
}

/// The session of the request under [key], a prompt's among them: the
/// panel's press carries only the key, and may come after the plaque moved
/// on to another request.
String? _sessionOf(AppController controller, String key) {
  if (key.startsWith(ConsentRequest._setting)) {
    final id = key.substring(ConsentRequest._setting.length);
    for (final ask in controller.settingAsks) {
      if (ask.id == id) return ask.sessionId;
    }
    return null;
  }
  if (!key.startsWith(ConsentRequest._privacy)) return _sessionOfKey(key);
  final request = key.substring(ConsentRequest._privacy.length);
  for (final prompt in controller.privacyPrompts?.pending ?? const []) {
    if (prompt.request == request) return prompt.sessionId;
  }
  return null;
}
