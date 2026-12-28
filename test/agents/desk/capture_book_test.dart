import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/capture_book.dart';
import 'package:saqlume/agents/desk/screen_capture.dart';
import 'package:saqlume/core/model/settings.dart';

/// The pictures agents asked for under «ask», and the owner's word on each:
/// one ask per caller while it waits, one picture per answer, and two
/// minutes before the agent hears that the owner has not answered.
void main() {
  const session = CaptureSession(
    id: 'session-1',
    name: 'saqlume',
    cwd: '~/development/my/saqlume',
    vendor: 'claude',
  );
  final asked = DateTime.utc(2026, 10, 20, 9);

  CaptureBook book() {
    final made = CaptureBook(now: () => asked);
    addTearDown(made.dispose);
    return made;
  }

  test('an ask waits for the owner', () async {
    final captures = book();
    CaptureAnswer? answer;

    unawaited(
      captures
          .ask(session, const ScreenSubject())
          .then((said) => answer = said),
    );
    await pumpEventQueue();

    expect(answer, isNull);
    expect(captures.pending.single.key, 'session:session-1');
    expect(captures.pending.single.subject, isA<ScreenSubject>());
    expect(captures.pending.single.askedAt, asked);

    captures.settle('session:session-1', allow: true);
    await pumpEventQueue();

    expect(answer, CaptureAnswer.allowed);
    expect(captures.pending, isEmpty);
  });

  test('a repeat of the same picture while waiting is the same ask', () async {
    for (final (asked, again) in const [
      (ScreenSubject(), ScreenSubject()),
      (
        WindowSubject(id: 42, app: 'Simulator'),
        WindowSubject(id: 42, app: 'Simulator', title: 'iPhone 17'),
      ),
    ]) {
      final captures = book();
      var told = 0;
      captures.addListener(() => told += 1);

      final first = captures.ask(session, asked);
      final second = captures.ask(session, again);

      expect(captures.pending, hasLength(1));
      expect(told, 1);
      captures.settle(session.key, allow: true);
      expect(await first, CaptureAnswer.allowed);
      expect(await second, CaptureAnswer.allowed);
    }
  });

  /// The owner allows what the plaque names: a yes to the screen is not a
  /// yes to a window, nor to another window.
  test('a repeat of another picture asks anew', () async {
    for (final (asked, again) in const [
      (ScreenSubject(), WindowSubject(id: 42, app: 'Simulator')),
      (WindowSubject(id: 42, app: 'Simulator'), ScreenSubject()),
      (
        WindowSubject(id: 42, app: 'Simulator'),
        WindowSubject(id: 43, app: 'Simulator'),
      ),
    ]) {
      final captures = book();
      final first = captures.ask(session, asked);
      final second = captures.ask(session, again);

      expect(await first, CaptureAnswer.unanswered);
      expect(captures.pending.single.subject, same(again));
      captures.settle(session.key, allow: true);
      expect(await second, CaptureAnswer.allowed);
    }
  });

  test('allow without remember covers one ask', () async {
    final captures = book();
    final first = captures.ask(session, const ScreenSubject());
    captures.settle(session.key, allow: true);
    expect(await first, CaptureAnswer.allowed);

    CaptureAnswer? next;
    unawaited(
      captures.ask(session, const ScreenSubject()).then((said) => next = said),
    );
    await pumpEventQueue();

    expect(next, isNull);
    expect(captures.pending, hasLength(1));
  });

  /// By the owner's word of 2026-10-20: «а если сессии нужно делать много
  /// снимков, и я хочу ей дать добро на это?».
  group('allowed for the session', () {
    const other = CaptureSession(id: 'session-2', name: 'kj');

    Future<CaptureAnswer?> answerOf(
      CaptureBook captures,
      CaptureCaller caller,
    ) async {
      CaptureAnswer? said;
      unawaited(
        captures
            .ask(caller, const ScreenSubject())
            .then((answer) => said = answer),
      );
      await pumpEventQueue();
      return said;
    }

    test('covers its next pictures, unasked', () async {
      final captures = book();
      final first = captures.ask(session, const ScreenSubject());
      captures.settle(session.key, allow: true, forSession: true);
      expect(await first, CaptureAnswer.allowed);
      var told = 0;
      captures.addListener(() => told += 1);

      expect(await answerOf(captures, session), CaptureAnswer.allowed);
      expect(
        await captures.ask(
          session,
          const WindowSubject(id: 42, app: 'Simulator'),
        ),
        CaptureAnswer.allowed,
      );
      expect(captures.pending, isEmpty);
      expect(told, 0);
    });

    test('covers no other session', () async {
      final captures = book();
      final first = captures.ask(session, const ScreenSubject());
      captures.settle(session.key, allow: true, forSession: true);
      await first;

      expect(await answerOf(captures, other), isNull);
      expect(captures.pending.single.key, other.key);
    });

    test('ends with the session', () async {
      final captures = book();
      final first = captures.ask(session, const ScreenSubject());
      captures.settle(session.key, allow: true, forSession: true);
      await first;

      captures.sessionsLeft({'session-2'});
      expect(await answerOf(captures, session), isNull);
    });

    test('is taken back by «Always deny»', () async {
      final captures = book();
      final first = captures.ask(session, const ScreenSubject());
      captures.settle(session.key, allow: true, forSession: true);
      await first;

      captures
        ..followPolicy(AgentRunPolicy.deny)
        ..followPolicy(AgentRunPolicy.ask);
      expect(await answerOf(captures, session), isNull);
    });

    test(
      'is not given by a refusal, nor to a program outside sessions',
      () async {
        final captures = book();
        final refused = captures.ask(session, const ScreenSubject());
        captures.settle(session.key, allow: false, forSession: true);
        expect(await refused, CaptureAnswer.denied);
        expect(await answerOf(captures, session), isNull);

        final outside = captures.ask(
          const CaptureOutsider(),
          const ScreenSubject(),
        );
        captures.settle('outside', allow: true, forSession: true);
        expect(await outside, CaptureAnswer.allowed);
        expect(await answerOf(captures, const CaptureOutsider()), isNull);
      },
    );
  });

  test('no answer in two minutes is unanswered', () {
    fakeAsync((time) {
      final captures = CaptureBook(now: () => asked);
      CaptureAnswer? answer;
      unawaited(
        captures
            .ask(session, const ScreenSubject())
            .then((said) => answer = said),
      );

      time.elapse(const Duration(seconds: 120) - const Duration(seconds: 1));
      expect(answer, isNull);
      time.elapse(const Duration(seconds: 1));

      expect(answer, CaptureAnswer.unanswered);
      expect(captures.pending, isEmpty);
      captures.dispose();
    });
  });

  /// Without the right to record the screen there is nothing to allow: the
  /// owner is told so on the plaque, which leads to System Settings, and the
  /// agent has already heard `screen_recording_needed`.
  group('the right to record missing', () {
    test('tells the owner, even for a session allowed', () async {
      final captures = book();
      final first = captures.ask(session, const ScreenSubject());
      captures.settle(session.key, allow: true, forSession: true);
      expect(await first, CaptureAnswer.allowed);

      captures.tellRecordingMissing(
        session,
        const SoughtWindow(app: 'Simulator', title: 'iPhone 17'),
      );

      final told = captures.pending.single;
      expect(told.key, session.key);
      expect(told.recordingMissing, isTrue);
      expect(
        told.subject,
        isA<SoughtWindow>()
            .having((window) => window.app, 'app', 'Simulator')
            .having((window) => window.title, 'title', 'iPhone 17'),
      );
    });

    test('goes once answered, whatever the answer', () {
      for (final allow in [true, false]) {
        final captures = book();
        captures.tellRecordingMissing(session, const ScreenSubject());
        captures.settle(session.key, allow: allow);
        expect(captures.pending, isEmpty);
      }
    });

    test('goes after the wait unanswered', () {
      fakeAsync((time) {
        final captures = CaptureBook(now: () => asked);
        captures.tellRecordingMissing(session, const ScreenSubject());

        time.elapse(const Duration(seconds: 120) - const Duration(seconds: 1));
        expect(captures.pending, hasLength(1));
        time.elapse(const Duration(seconds: 1));

        expect(captures.pending, isEmpty);
        captures.dispose();
      });
    });

    test('allows no session: there was nothing to allow', () async {
      final captures = book();
      captures.tellRecordingMissing(session, const ScreenSubject());
      captures.settle(session.key, allow: true, forSession: true);

      unawaited(captures.ask(session, const ScreenSubject()));

      expect(captures.pending.single.recordingMissing, isFalse);
    });

    test('told again for the same picture is one plaque', () {
      final captures = book();
      captures.tellRecordingMissing(session, const SoughtWindow(app: 'Yandex'));
      var told = 0;
      captures.addListener(() => told += 1);

      captures.tellRecordingMissing(session, const SoughtWindow(app: 'Yandex'));

      expect(captures.pending, hasLength(1));
      expect(told, 0);
    });

    test('another picture, or an ask once granted, takes its place', () async {
      final captures = book();
      captures.tellRecordingMissing(session, const SoughtWindow(app: 'Yandex'));

      captures.tellRecordingMissing(session, const SoughtWindow(app: 'Xcode'));
      expect((captures.pending.single.subject as SoughtWindow).app, 'Xcode');

      final asked = captures.ask(session, const ScreenSubject());
      expect(captures.pending.single.recordingMissing, isFalse);
      captures.settle(session.key, allow: true);
      expect(await asked, CaptureAnswer.allowed);
    });

    test('an ask waiting is ended by the notice', () async {
      final captures = book();
      final asked = captures.ask(session, const ScreenSubject());

      captures.tellRecordingMissing(session, const ScreenSubject());

      expect(await asked, CaptureAnswer.unanswered);
      expect(captures.pending.single.recordingMissing, isTrue);
    });
  });

  test('the outsider asks under its own key', () async {
    final captures = book();

    final outside = captures.ask(
      const CaptureOutsider(),
      const ScreenSubject(),
    );
    final own = captures.ask(session, const ScreenSubject());

    expect(captures.pending.map((ask) => ask.key), [
      'outside',
      'session:session-1',
    ]);
    captures.settle('outside', allow: false);
    expect(await outside, CaptureAnswer.denied);
    expect(captures.pending.single.key, 'session:session-1');
    captures.settle(session.key, allow: true);
    expect(await own, CaptureAnswer.allowed);
  });

  test('the setting decides what waits', () async {
    final captures = book();
    final outside = captures.ask(
      const CaptureOutsider(),
      const ScreenSubject(),
    );
    final own = captures.ask(session, const ScreenSubject());

    captures.followPolicy(AgentRunPolicy.ask);
    expect(captures.pending, hasLength(2));
    captures.followPolicy(AgentRunPolicy.deny);

    expect(await outside, CaptureAnswer.denied);
    expect(await own, CaptureAnswer.denied);
    expect(captures.pending, isEmpty);
  });

  test('a session that left takes its ask with it', () async {
    final captures = book();
    final own = captures.ask(session, const ScreenSubject());
    unawaited(captures.ask(const CaptureOutsider(), const ScreenSubject()));

    captures.sessionsLeft({'session-2'});

    expect(await own, CaptureAnswer.unanswered);
    expect(captures.pending.single.key, 'outside');
  });

  test('the caller reads from the call', () {
    expect(CaptureCaller.fromCall(null), isA<CaptureOutsider>());
    expect(
      CaptureCaller.fromCall({'standing': 'outside'}),
      isA<CaptureOutsider>(),
    );
    final own = CaptureCaller.fromCall({
      'standing': 'own',
      'session': {
        'id': 'session-1',
        'name': 'saqlume',
        'cwd': '~/x',
        'vendor': 'codex',
      },
    });
    expect(own, isA<CaptureSession>());
    expect((own as CaptureSession).name, 'saqlume');
    expect(own.cwd, '~/x');
    expect(own.key, 'session:session-1');
    expect(
      () => CaptureCaller.fromCall({'standing': 'foreign'}),
      throwsFormatException,
    );
    expect(
      () => CaptureCaller.fromCall({'standing': 'own'}),
      throwsFormatException,
    );
  });
}
