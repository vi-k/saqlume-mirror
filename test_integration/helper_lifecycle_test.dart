// Every step below waits up to its own 20 or 30 seconds and says which step it
// was, and a helper killed and started again takes seven of them. The default
// 30 seconds of the whole case ran out first in a loaded full check of task
// 159 and said only "timed out": the bound is above what the steps add up to,
// so a slow step names itself.
@Timeout(Duration(minutes: 4))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/ipc/unix_socket_transport.dart';

import '../test/support/fake_native_host.dart';

/// The app and the helper as two processes, over a real socket.
///
/// Every other Dart case drives the client against a scripted transport, which
/// can answer but cannot die. What is only provable here is that the helper
/// outlives the app, that the app outlives the helper, and that neither one
/// closing is a command to the other.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HelperSupervisor supervisor;

  setUpAll(HelperSupervisor.reapStrays);

  setUp(() {
    supervisor = HelperSupervisor();
    FakeNativeHost();
  });

  tearDown(() async {
    await supervisor.dispose();
  });

  test('the app is answered by a helper it did not start', () async {
    await supervisor.start();

    final controller = supervisor.attach();
    await controller.start();

    expect(
      await waitFor(() => controller.isConnected),
      isTrue,
      reason: 'the app never reached a helper that was listening',
    );
    expect(
      await waitFor(() => controller.snapshot != null),
      isTrue,
      reason: 'the app connected but was never told what the machine looks like',
    );
    // The overview draws a day, and asking for it is part of connecting.
    expect(
      await waitFor(() => controller.processorSeries.buckets.isNotEmpty),
      isTrue,
      reason: 'the day the overview draws never arrived',
    );

    await supervisor.release(controller);
  });

  test('a helper killed outright leaves the app stale until it is back', () async {
    await supervisor.start();
    final controller = supervisor.attach();
    await controller.start();
    expect(await waitFor(() => controller.snapshot != null), isTrue);

    // Not a shutdown: the helper is given no chance to tidy up, which is the
    // case `launchd` restarts it from.
    supervisor.kill();

    expect(
      await waitFor(() => !controller.isConnected),
      isTrue,
      reason: 'the app kept reporting a helper that was gone',
    );
    // Said once the helper has been away for the grace, not at the first
    // moment: see [AppController.isStale].
    expect(
      await waitFor(() => controller.isStale),
      isTrue,
      reason: 'a disconnected app must say its numbers are old, not drop them',
    );

    await supervisor.start();

    expect(
      await waitFor(() => controller.isConnected, timeout: const Duration(seconds: 30)),
      isTrue,
      reason: 'the app never found the helper that came back',
    );
    expect(
      await waitFor(() => !controller.isStale, timeout: const Duration(seconds: 30)),
      isTrue,
      reason: 'the reconnected app is still showing what it had before',
    );

    await supervisor.release(controller);
  });

  test('closing the app is not a command to stop the helper', () async {
    await supervisor.start();
    final controller = supervisor.attach();
    await controller.start();
    expect(await waitFor(() => controller.isConnected), isTrue);

    await supervisor.release(controller);
    await Future<void>.delayed(const Duration(seconds: 1));

    expect(
      supervisor.isRunning,
      isTrue,
      reason: 'the helper stopped when the window closed',
    );

    // Still serving, not merely alive: a second app finds it the way the first
    // one did.
    final second = supervisor.attach();
    await second.start();
    expect(
      await waitFor(() => second.isConnected),
      isTrue,
      reason: 'the helper survived the app but stopped answering',
    );
    await supervisor.release(second);
  });
}

/// Starts, kills and restarts the real helper the way `launchd` does.
final class HelperSupervisor {
  HelperSupervisor() {
    // `sun_path` holds 104 bytes, and the socket lives several directories under
    // the home. A deep temporary directory does not fit, and the helper then
    // silently never listens. The pid says whose the home is
    // (`scripts/reap_test_helpers.sh`).
    _home = Directory('$_homeRoot/$_homePrefix$pid-${_suffix()}');
    _home.createSync(recursive: true);
  }

  static final _executable = File('native/.build/debug/SaqlumeHelper');
  static const _homeRoot = '/private/tmp';
  static const _homePrefix = 'sq-lifecycle-';

  late final Directory _home;
  Process? _process;
  final Set<AppController> _attached = {};

  String get socketPath =>
      '${_home.path}/Library/Application Support/Saqlume/run/helper.sock';

  bool get isRunning {
    final process = _process;
    if (process == null) return false;
    // Signal zero asks whether the process is there without disturbing it.
    return Process.runSync('kill', ['-0', '${process.pid}']).exitCode == 0;
  }

  /// Kills helpers left behind by a run that was killed before its teardown.
  ///
  /// The work is in `scripts/reap_test_helpers.sh` rather than here: the Swift
  /// suite spawns the real helper too, and one reaper that both entry points
  /// call is better than one per suite that each know half the strays.
  static void reapStrays() {
    final result = Process.runSync('scripts/reap_test_helpers.sh', const []);
    final said = (result.stdout as String).trim();
    if (said.isNotEmpty) stdout.writeln(said);
  }

  Future<void> start() async {
    expect(
      _executable.existsSync(),
      isTrue,
      reason: 'build the package first: swift build --package-path native',
    );
    _process = await Process.start(
      _executable.absolute.path,
      const [],
      environment: {
        'CFFIXED_USER_HOME': _home.path,
        // The debug binary is instrumented, and without this it drops a
        // `default.profraw` into whatever directory it was started from. The
        // repository is not a scratch space.
        'LLVM_PROFILE_FILE': '${_home.path}/helper.profraw',
      },
    );
    final listening = await waitFor(
      () => File(socketPath).existsSync(),
      timeout: const Duration(seconds: 30),
    );
    expect(listening, isTrue, reason: 'the helper never opened its socket');
  }

  void kill() {
    _process?.kill(ProcessSignal.sigkill);
    _process = null;
  }

  AppController attach() {
    final controller = AppController(
      client: HelperClient(transport: UnixSocketTransport(socketPath)),
      // How long the grace is is not what these cases prove, that there is
      // one is; the default five seconds only made a killed helper's case
      // longer.
      staleGrace: const Duration(seconds: 1),
    );
    _attached.add(controller);
    return controller;
  }

  /// A case that is done with a controller says so, so teardown does not close
  /// it a second time.
  Future<void> release(AppController controller) async {
    if (_attached.remove(controller)) await controller.close();
  }

  Future<void> dispose() async {
    // Closed and waited for, not disposed and left: what a controller unwinds
    // is asynchronous to the last step, and the two lines below kill the helper
    // and delete the home its reconnection loop is still pointed at.
    for (final controller in _attached.toList()) {
      await controller.close();
    }
    _attached.clear();
    _process?.kill(ProcessSignal.sigkill);
    _process = null;
    if (_home.existsSync()) _home.deleteSync(recursive: true);
  }

  static String _suffix() =>
      DateTime.now().microsecondsSinceEpoch.toRadixString(36);
}

/// Polls a condition instead of sleeping a guessed amount. Two processes and a
/// socket do not settle on a schedule, and a fixed wait is either slow or flaky.
Future<bool> waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (condition()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  return condition();
}
