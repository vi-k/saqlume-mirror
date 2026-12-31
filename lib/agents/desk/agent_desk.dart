import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/scheduler.dart';

import '../../console/console_fonts.dart';
import '../../core/ipc/app_call.dart';
import '../../core/ipc/helper_client.dart';
import '../../core/ipc/routine_calls.dart';
import '../../core/model/settings.dart';
import '../../core/native/native_control.dart' show CodeEditor, MonospaceFont;
import 'capture_book.dart';
import 'privacy_prompt.dart';
import 'run_book.dart';
import 'run_journal.dart';
import 'screen_capture.dart';

/// Which process is answering, and from which build: what an agent asks
/// before it trusts a picture to carry the change it just made.
///
/// The owner rebuilds all day, and an agent that looks at the window after a
/// rebuild is looking at whatever process is still running. The moment the
/// process started against the moment the bundle was made answers whether
/// that process is the new build; the version alone stands still between
/// builds.
final class AppFacts {
  AppFacts({
    required this.pid,
    required this.startedAt,
    required this.buildAt,
    required this.version,
  });

  final int pid;
  final DateTime startedAt;

  /// Null when nothing in the bundle can say: see `buildMoment`.
  final DateTime? buildAt;

  /// Null when the bundle's plist does not say: see `bundleVersion`. An
  /// invented number would be worse than none.
  final String? version;

  Map<String, Object?> toJson() => {
    'pid': pid,
    'started_at': wireMoment(startedAt),
    'build_at': buildAt == null ? null : wireMoment(buildAt!),
    'version': version,
  };
}

/// A moment as the protocol spells it: ISO-8601 in UTC, as the snapshot's
/// moments are written by the window.
String wireMoment(DateTime moment) => moment.toUtc().toIso8601String();

/// How the window takes pictures on Linux (task 112, design §3), where no
/// program pictures the screen by itself: the window draws itself, and the
/// screen or another app's window is the owner's pick in KDE's dialog,
/// through the desktop portal. Null on the Mac.
abstract interface class DesktopPictures {
  /// A PNG of the window as it is drawn, at [scale] pixels a point.
  Future<Uint8List> ownWindow(int scale);

  /// Opens KDE's dialog and waits for it: the picture's file, or null when
  /// the owner turned it down. Throws [CaptureFailure] when the portal
  /// fails.
  Future<String?> pick();

  /// Closes the dialog [pick] waits on; [pick] then answers null.
  Future<void> cancel();

  /// The picture of [path] at [scale]: the dialog's are in real pixels, and
  /// a scale of 1 is the screen's points. The file goes: the owner's
  /// Pictures folder is not where the agents' are kept.
  Future<Uint8List> read(String path, int scale);

  /// Tells the owner who asks for the dialog he sees, which names nobody:
  /// a quiet banner, while [pick] waits.
  void asking(CaptureCaller caller, CaptureSubject subject);

  /// The dialog answered: what [asking] told goes.
  void asked(CaptureCaller caller);
}

/// Answers what the helper asks the window on an agent's behalf.
///
/// The helper has already checked what only it can check — which session the
/// caller is in, whether the owner made it Saqlume's, their «never» for
/// captures — and passes the answer to the agent as it is, so the payloads
/// here are the contract. A failure is one of the codes the helper lets
/// through (`capture_failed`, `capture_denied`, `capture_disabled`,
/// `no_such_window`, `screen_recording_needed`, `awaiting_owner`,
/// `unknown_run`, `request_failed`), or `unknown_call` for
/// a call this build does not answer, or a [RunRefusal] code such as `too_many_waiting`; the
/// helper turns any word it does not know into its own generic failure, and
/// the window's journal keeps the word.
final class AgentDesk {
  AgentDesk({
    required this._client,
    required this._capture,
    required this._facts,
    required this._runs,
    required this._captures,
    required this._capturePolicy,
    required this._note,
    this._privacyPrompts,
    this._desktop,
    this._desktopWait,
    this._fonts = _noFonts,
    this._editors = _noEditors,
    RoutineCalls? Function()? routine,
    Future<void> Function()? settled,
  }) : _routine = routine ?? _noRoutine,
       _settled = settled ?? _framesDrawn;

  /// Linux's pictures (task 112); null on the Mac.
  final DesktopPictures? _desktop;

  /// How long KDE's dialog is waited for: as long as the plaque is
  /// ([CaptureBook.wait]) with none given, so that the agent hears
  /// `awaiting_owner` before the helper gives up.
  final Duration? _desktopWait;

  /// The names an agent may call this window by on Linux: the program's,
  /// and the application id the desktop knows it by.
  static const _ownNames = {'saqlume', 'app.saqlume'};

  static RoutineCalls? _noRoutine() => null;

  static Future<List<MonospaceFont>> _noFonts() async => const [];
  static Future<List<CodeEditor>> _noEditors() async => const [];

  /// The console's fonts and the code editors this computer has: what a
  /// session may name in the settings (task 561).
  final Future<List<MonospaceFont>> Function() _fonts;
  final Future<List<CodeEditor>> Function() _editors;

  /// What starts and ends a periodic run's session (task 84): the window,
  /// while it is up; none, and the helper hears `no_window`.
  final RoutineCalls? Function() _routine;

  final HelperClient _client;
  final ScreenCapture _capture;
  final AppFacts _facts;
  final RunBook _runs;
  final CaptureBook _captures;

  /// The owner's `agent_capture_policy` as the window holds it now: they may
  /// have moved it while the helper's call was on its way, and the `ask` the
  /// call carries is what the helper read before.
  final AgentRunPolicy Function() _capturePolicy;

  /// The prompts macOS shows in Saqlume's name, which the plaque says while
  /// they are up: see [PrivacyPrompt]. The helper is answered at once,
  /// whatever comes of it.
  final PrivacyPromptBook? _privacyPrompts;

  /// Waits until the plaque the owner just answered is off the screen, so
  /// the picture does not show it.
  final Future<void> Function() _settled;

  /// Two frames: the one that drops the plaque from the tree, and the one
  /// that draws the window without it.
  static Future<void> _framesDrawn() async {
    await SchedulerBinding.instance.endOfFrame;
    await SchedulerBinding.instance.endOfFrame;
  }

  /// The console's journal: where a refused answer is told, since there is
  /// nobody to tell it to.
  final void Function(String line) _note;

  StreamSubscription<AppCall>? _calls;
  final Set<Future<void>> _answering = {};

  void start() {
    _calls ??= _client.appCalls.listen((call) {
      // Each call answered on its own: a slow capture must not hold
      // `describe_app` behind it, and the client hands each call over once.
      final answering = _handle(call);
      _answering.add(answering);
      unawaited(answering.whenComplete(() => _answering.remove(answering)));
    });
  }

  /// Stops hearing calls, and waits for the answers already under way.
  Future<void> dispose() async {
    final calls = _calls;
    _calls = null;
    await calls?.cancel();
    await Future.wait([..._answering]);
  }

  Future<void> _handle(AppCall call) async {
    final ({Map<String, Object?>? result, String? error}) answer;
    switch (call.name) {
      case 'capture':
        answer = await _captureFor(call.arguments);
      case 'installed':
        answer = await _installed(call.arguments);
      case 'describe_app':
        answer = (result: _facts.toJson(), error: null);
      case 'run':
        answer = await _run(call.arguments);
      case 'describe_run' || 'stop_run':
        answer = await _aboutRun(call.name, call.arguments);
      case 'privacy_prompt':
        answer = _toldOfPrompt(call.arguments);
      case 'privacy_prompt_done':
        answer = _toldOfAnswer(call.arguments);
      case 'routine_launch':
        answer = await _routineLaunch(call.arguments);
      case 'routine_end':
        answer = _routineEnd(call.arguments);
      case 'routine_say':
        answer = await _routineSay(call.arguments);
      case 'session_say':
        answer = await _sessionSay(call.arguments);
      case 'session_go_on':
        answer = await _sessionGoOn(call.arguments);
      case 'routine_terminal':
        answer = await _routineTerminal(call.arguments);
      case 'routine_terminal_end':
        answer = _routineTerminalEnd(call.arguments);
      default:
        answer = (result: null, error: 'unknown_call');
    }
    try {
      await _client.answerAppCall(
        call.callId,
        result: answer.result,
        error: answer.error,
      );
    } on HelperProtocolException catch (refusal) {
      // The helper would not take the answer — the call ended on its side, or
      // the answer was not one it reads. The agent has heard from the helper
      // already; what is left is to say so somewhere it can be read.
      _note('agent desk: ${call.name} answer refused: ${refusal.code}');
    } on Object catch (error) {
      // Nothing an answer meets may leave this handler: there is nobody above
      // it to catch it.
      _note('agent desk: ${call.name} answer lost: $error');
    }
  }

  /// `installed`: `{fonts}`, the standard one first under no name, or
  /// `{editors}`. A host that finds nothing answers `request_failed`: a list
  /// of none would refuse every font there is.
  Future<({Map<String, Object?>? result, String? error})> _installed(
    Map<String, Object?> arguments,
  ) async {
    try {
      switch (arguments['kind']) {
        case 'fonts':
          final fonts = await _fonts();
          if (fonts.isEmpty) break;
          return (
            result: {
              'fonts': [
                for (final (:family, :faces) in [
                  (family: '', faces: facesOfFont(fonts, standardConsoleFont)),
                  ...fonts,
                ])
                  {
                    'family': family,
                    'faces': [
                      for (final face in faces)
                        {'weight': face.weight, 'name': face.name},
                    ],
                  },
              ],
            },
            error: null,
          );
        case 'editors':
          return (
            result: {
              'editors': [
                for (final editor in await _editors())
                  {'id': editor.id, 'name': editor.name},
              ],
            },
            error: null,
          );
      }
    } on Object catch (error) {
      _note('agent desk: what is installed not found: $error');
    }
    return (result: null, error: 'request_failed');
  }

  /// `routine_launch`: `{}` once the session is under way, `{refused}`
  /// with the word of why not, which fails the run at once.
  Future<({Map<String, Object?>? result, String? error})> _routineLaunch(
    Map<String, Object?> arguments,
  ) async {
    final RoutineLaunchOrder order;
    try {
      order = RoutineLaunchOrder.fromCall(arguments);
    } on FormatException catch (error) {
      _note('agent desk: periodic launch unread: ${error.message}');
      return (result: null, error: 'request_failed');
    }
    final window = _routine();
    if (window == null) return (result: null, error: 'no_window');
    final refused = await window.launch(order);
    _note(
      'agent desk: periodic run ${order.run} of ${order.project}: '
      '${refused ?? 'launched'}',
    );
    return (result: {'refused': ?refused}, error: null);
  }

  /// `routine_end`: `{}` when the window ends the session; refused, the
  /// helper ends its process itself.
  ({Map<String, Object?>? result, String? error}) _routineEnd(
    Map<String, Object?> arguments,
  ) {
    final RoutineEndOrder order;
    try {
      order = RoutineEndOrder.fromCall(arguments);
    } on FormatException catch (error) {
      _note('agent desk: periodic end unread: ${error.message}');
      return (result: null, error: 'request_failed');
    }
    final window = _routine();
    if (window == null) return (result: null, error: 'no_window');
    if (!window.end(order)) return (result: null, error: 'request_failed');
    return (result: const {}, error: null);
  }

  /// `routine_say`: `{}` once the words went with Enter; refused, the
  /// helper asks again at a later tick.
  Future<({Map<String, Object?>? result, String? error})> _routineSay(
    Map<String, Object?> arguments,
  ) async {
    final RoutineSayOrder order;
    try {
      order = RoutineSayOrder.fromCall(arguments);
    } on FormatException catch (error) {
      _note('agent desk: periodic words unread: ${error.message}');
      return (result: null, error: 'request_failed');
    }
    final window = _routine();
    if (window == null) return (result: null, error: 'no_window');
    final said = await window.say(order);
    _note(
      'agent desk: periodic run ${order.run} of ${order.project}: '
      'its session ${said ? 'told to go on' : 'took no words'}',
    );
    if (!said) return (result: null, error: 'request_failed');
    return (result: const <String, Object?>{}, error: null);
  }

  /// `session_say`: `{}` once the words went with Enter; refused, the helper
  /// asks again a minute later.
  Future<({Map<String, Object?>? result, String? error})> _sessionSay(
    Map<String, Object?> arguments,
  ) async {
    final SessionSayOrder order;
    try {
      order = SessionSayOrder.fromCall(arguments);
    } on FormatException catch (error) {
      _note('agent desk: words for a session unread: ${error.message}');
      return (result: null, error: 'request_failed');
    }
    final window = _routine();
    if (window == null) return (result: null, error: 'no_window');
    final told = await window.tell(order);
    _note(
      'agent desk: session ${order.holder} '
      '${told ? 'told' : 'took no words'}',
    );
    if (!told) return (result: null, error: 'request_failed');
    return (result: const <String, Object?>{}, error: null);
  }

  /// `session_go_on`: `{}` once the words went with Enter; refused, the
  /// helper asks again a minute later.
  Future<({Map<String, Object?>? result, String? error})> _sessionGoOn(
    Map<String, Object?> arguments,
  ) async {
    final SessionGoOnOrder order;
    try {
      order = SessionGoOnOrder.fromCall(arguments);
    } on FormatException catch (error) {
      _note('agent desk: a session to go on unread: ${error.message}');
      return (result: null, error: 'request_failed');
    }
    final window = _routine();
    if (window == null) return (result: null, error: 'no_window');
    final told = await window.goOn(order);
    _note(
      'agent desk: session ${order.holder}, stopped by an error, '
      '${told ? 'told to go on' : 'took no words'}',
    );
    if (!told) return (result: null, error: 'request_failed');
    return (result: const <String, Object?>{}, error: null);
  }

  /// `routine_terminal`: `{}` once the run's line is in a terminal,
  /// `{refused}` with the word of why not, which ends the run at once.
  Future<({Map<String, Object?>? result, String? error})> _routineTerminal(
    Map<String, Object?> arguments,
  ) async {
    final RoutineTerminalOrder order;
    try {
      order = RoutineTerminalOrder.fromCall(arguments);
    } on FormatException catch (error) {
      _note('agent desk: run in a terminal unread: ${error.message}');
      return (result: {'refused': 'unread'}, error: null);
    }
    final window = _routine();
    if (window == null) return (result: {'refused': 'no_window'}, error: null);
    final refused = await window.terminal(order);
    _note(
      'agent desk: run ${order.run} of ${order.project}: '
      '${refused ?? 'in a terminal'}',
    );
    return (result: {'refused': ?refused}, error: null);
  }

  /// `routine_terminal_end`: the line not typed yet is not to be.
  ({Map<String, Object?>? result, String? error}) _routineTerminalEnd(
    Map<String, Object?> arguments,
  ) {
    final RoutineTerminalEndOrder order;
    try {
      order = RoutineTerminalEndOrder.fromCall(arguments);
    } on FormatException catch (error) {
      _note('agent desk: end in a terminal unread: ${error.message}');
      return (result: null, error: 'request_failed');
    }
    _routine()?.terminalEnd(order);
    return (result: const {}, error: null);
  }

  ({Map<String, Object?>? result, String? error}) _toldOfPrompt(
    Map<String, Object?> arguments,
  ) {
    try {
      _privacyPrompts?.add(PrivacyPrompt.fromCall(arguments));
      return (result: const {}, error: null);
    } on FormatException catch (error) {
      _note('agent desk: privacy prompt unread: ${error.message}');
      return (result: null, error: 'request_failed');
    }
  }

  /// macOS's prompt has its answer: the plaque about it goes.
  ({Map<String, Object?>? result, String? error}) _toldOfAnswer(
    Map<String, Object?> arguments,
  ) {
    switch (arguments['request']) {
      case final String request when request.isNotEmpty:
        _privacyPrompts?.remove(request);
        return (result: const {}, error: null);
      case final other:
        _note('agent desk: privacy prompt answer unread: request $other');
        return (result: null, error: 'request_failed');
    }
  }

  /// Answers at once, whatever the owner is yet to say: the helper waits five
  /// seconds for the window, and the owner may be away for an hour. The agent
  /// asks `describe_run` until the status is final.
  Future<({Map<String, Object?>? result, String? error})> _run(
    Map<String, Object?> arguments,
  ) async {
    try {
      final run = await _runs.ask(RunAsk.fromCall(arguments));
      return (
        result: {'run_id': run.runId, 'status': run.status.wireName},
        error: null,
      );
    } on RunRefusal catch (refusal) {
      _note('agent desk: run refused: $refusal');
      return (result: null, error: refusal.code);
    } on Object catch (error) {
      _note('agent desk: run refused: $error');
      return (result: null, error: 'request_failed');
    }
  }

  /// A run is told only to the session that asked for it, and another
  /// session's is `unknown_run` exactly as one that never was: a run id is not
  /// a secret, and stopping someone else's build is not a thing to lend.
  Future<({Map<String, Object?>? result, String? error})> _aboutRun(
    String name,
    Map<String, Object?> arguments,
  ) async {
    final (runId, sessionId) = switch (arguments) {
      {'run_id': final String runId, 'session': {'id': final String session}} =>
        (runId, session),
      _ => (null, null),
    };
    if (runId == null || sessionId == null) {
      _note('agent desk: $name refused: $arguments');
      return (result: null, error: 'request_failed');
    }
    final known = _runs.describe(runId);
    if (known == null || known.sessionId != sessionId) {
      return (result: null, error: 'unknown_run');
    }
    try {
      final run = name == 'stop_run' ? await _runs.stop(runId) : known;
      if (run == null) return (result: null, error: 'unknown_run');
      return (result: runFacts(run), error: null);
    } on Object catch (error) {
      _note('agent desk: $name failed: $error');
      return (result: null, error: 'request_failed');
    }
  }

  /// Under «ask» the owner is asked first, on the plaque the runs use, and
  /// the call waits for him: up to [CaptureBook.wait], then `awaiting_owner`.
  /// A window is found before he is asked, so the plaque names the very
  /// window the picture is then taken of; none found is `no_such_window`,
  /// and there is nothing to ask him about.
  Future<({Map<String, Object?>? result, String? error})> _captureFor(
    Map<String, Object?> arguments,
  ) async {
    try {
      final (app, title) = switch ((arguments['app'], arguments['title'])) {
        (null, null) => (null, null),
        (final String app, null) => (app, null),
        (final String app, final String title) => (app, title),
        final other => throw CaptureFailure('a window of $other'),
      };
      // A JSON number: the helper writes 2, and it may read back as 2.0.
      final scale = switch (arguments['scale']) {
        null => 1,
        final num number when number == number.roundToDouble() =>
          number.toInt(),
        final other => throw CaptureFailure('a scale of $other'),
      };
      final caller = CaptureCaller.fromCall(arguments['caller']);
      final policy = _capturePolicy();
      if (policy == AgentRunPolicy.deny) {
        return (result: null, error: 'capture_disabled');
      }
      if (_desktop case final desktop?) {
        return await _captureOnDesktop(
          desktop,
          app: app,
          title: title,
          scale: scale,
          caller: caller,
          policy: policy,
        );
      }
      // Nothing to ask the owner about: the agent hears it at once, and the
      // plaque tells the owner where the right is given.
      if (!await _capture.mayRecord()) {
        _captures.tellRecordingMissing(
          caller,
          app == null
              ? const ScreenSubject()
              : SoughtWindow(app: app, title: title),
        );
        return (result: null, error: 'screen_recording_needed');
      }
      final CaptureSubject subject;
      if (app == null) {
        subject = const ScreenSubject();
      } else {
        final found = await _capture.find(app: app, title: title);
        if (found == null) return (result: null, error: 'no_such_window');
        subject = found;
      }
      if (policy == AgentRunPolicy.ask) {
        switch (await _captures.ask(caller, subject)) {
          case CaptureAnswer.allowed:
            await _settled();
          case CaptureAnswer.denied:
            return (result: null, error: 'capture_denied');
          case CaptureAnswer.unanswered:
            return (result: null, error: 'awaiting_owner');
        }
      }
      final taken = await _capture.take(subject, scale: scale);
      return (
        result: {
          'path': taken.path,
          'width': taken.width,
          'height': taken.height,
          'taken_at': wireMoment(taken.takenAt),
          'app_started': wireMoment(_facts.startedAt),
          'app_build': _facts.buildAt == null
              ? null
              : wireMoment(_facts.buildAt!),
        },
        error: null,
      );
    } on ScreenRecordingNeeded {
      return (result: null, error: 'screen_recording_needed');
    } on Object catch (error) {
      _note('agent desk: capture failed: $error');
      return (result: null, error: 'capture_failed');
    }
  }

  /// Linux (task 112, design §3). The window itself is drawn by Flutter,
  /// after the plaque under «ask». The screen or another app's window is
  /// KDE's dialog, under «ask» and «always allow» alike — the owner's
  /// answer to question 1 of task 112: the dialog is his consent, and an
  /// app named is only what the banner tells him to pick.
  Future<({Map<String, Object?>? result, String? error})> _captureOnDesktop(
    DesktopPictures desktop, {
    required String? app,
    required String? title,
    required int scale,
    required CaptureCaller caller,
    required AgentRunPolicy policy,
  }) async {
    if (!ScreenCapture.scales.contains(scale)) {
      throw CaptureFailure('no scale of $scale');
    }
    final CaptureResult taken;
    if (app != null && _ownNames.contains(app.toLowerCase())) {
      if (policy == AgentRunPolicy.ask) {
        switch (await _captures.ask(
          caller,
          WindowSubject(id: 0, app: app, title: title),
        )) {
          case CaptureAnswer.allowed:
            await _settled();
          case CaptureAnswer.denied:
            return (result: null, error: 'capture_denied');
          case CaptureAnswer.unanswered:
            return (result: null, error: 'awaiting_owner');
        }
      }
      taken = await _capture.keepPicture(
        await desktop.ownWindow(scale),
        kind: 'window',
      );
    } else {
      final subject = app == null
          ? const ScreenSubject()
          : SoughtWindow(app: app, title: title);
      desktop.asking(caller, subject);
      final String? path;
      try {
        final picked = desktop.pick();
        final answered = Completer<bool>();
        final timer = Timer(
          _desktopWait ?? _captures.wait,
          () => answered.complete(true),
        );
        void done() {
          if (!answered.isCompleted) answered.complete(false);
        }

        unawaited(
          picked.then<void>((_) => done(), onError: (Object _) => done()),
        );
        final late = await answered.future;
        timer.cancel();
        if (late) {
          await desktop.cancel();
          unawaited(picked.then<void>((_) {}, onError: (Object _) {}));
          return (result: null, error: 'awaiting_owner');
        }
        path = await picked;
      } finally {
        desktop.asked(caller);
      }
      if (path == null) return (result: null, error: 'capture_denied');
      taken = await _capture.keepPicture(
        await desktop.read(path, scale),
        kind: app == null ? 'screen' : 'window',
      );
    }
    return (
      result: {
        'path': taken.path,
        'width': taken.width,
        'height': taken.height,
        'taken_at': wireMoment(taken.takenAt),
        'app_started': wireMoment(_facts.startedAt),
        'app_build': _facts.buildAt == null
            ? null
            : wireMoment(_facts.buildAt!),
      },
      error: null,
    );
  }
}

/// A run as `describe_run` and `stop_run` tell it. What a run does not have
/// yet — a code before it ends, a start it never had — is left out rather than
/// sent as null.
Map<String, Object?> runFacts(RunRecord run) => {
  'run_id': run.runId,
  'status': run.status.wireName,
  'exit_code': ?run.exitCode,
  'output_path': run.outputPath,
  if (run.startedAt case final at?) 'started_at': wireMoment(at),
  if (run.endedAt case final at?) 'ended_at': wireMoment(at),
  'message': ?run.message,
};
