import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/panel/compact_panel.dart';
import 'package:saqlume/panel/panel_host.dart';

/// Whether words [openSession] was to type are given up on: the panel puts
/// the holder's note back in its box then (task 48 of the tracker).
void main() {
  AgentSession row({
    String? jobId,
    String? threadId,
    String? cwd,
    String? tty,
    AgentVendor vendor = AgentVendor.claude,
  }) => AgentSession(
    id: 'row',
    vendor: vendor,
    state: AgentSessionState.waitingInput,
    stateName: 'waiting_input',
    cwdBasename: 'x',
    cwd: cwd,
    jobId: jobId,
    threadId: threadId,
    tty: tty,
    own: true,
  );

  Future<int> drops(_Host host, AgentSession session, {String? typing}) async {
    var dropped = 0;
    await openSession(
      host,
      session,
      typing: typing,
      send: true,
      onDropped: () => dropped++,
    );
    return dropped;
  }

  test('a console that takes the words drops nothing', () async {
    final host = _Host();
    expect(await drops(host, row(jobId: 'job-1'), typing: 'note'), 0);
    expect(host.typed, ['note']);
  });

  test(
    'words the console gives up on are dropped once, however told',
    () async {
      final host = _Host()..dropTwice = true;
      expect(await drops(host, row(jobId: 'job-1'), typing: 'note'), 1);
    },
  );

  test('a conversation resumed types nothing: the words are dropped', () async {
    final host = _Host();
    final thread = row(
      vendor: AgentVendor.codex,
      threadId: 'thread-1',
      cwd: '/tmp/x',
    );
    expect(await drops(host, thread, typing: 'note'), 1);
    expect(host.resumed, ['thread-1']);
  });

  test('a row that opens nothing drops the words', () async {
    expect(await drops(_Host(), row(), typing: 'note'), 1);
  });

  test('nothing to type is nothing dropped', () async {
    expect(await drops(_Host(), row()), 0);
  });
}

final class _Host implements PanelHost {
  final List<String> typed = [];
  final List<String> resumed = [];

  /// The console calls back twice, as no console should: the panel must
  /// still put the note back once.
  var dropTwice = false;

  @override
  Future<bool> openConsole(
    String jobId, {
    String? typing,
    bool send = false,
    void Function()? onDropped,
  }) async {
    if (typing != null) typed.add(typing);
    if (dropTwice) {
      onDropped?.call();
      onDropped?.call();
    }
    return true;
  }

  @override
  bool showsAnotherJob(String tty, String job) => false;

  @override
  void resumeThread(String folder, String thread) => resumed.add(thread);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
