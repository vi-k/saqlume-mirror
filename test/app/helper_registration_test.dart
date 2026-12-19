import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/core/platform/linux_host.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/window_memory_file.dart';

import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';

/// Registering used to be one call, and the owner pressed it three times in one
/// day without getting a running helper. Ad-hoc signing ties the launch
/// constraint to the file's hash, so a rebuilt helper is a different program to
/// the system: the old registration record refuses it, a live job survives the
/// unregistration that would clear that record, and only the third step was ever
/// on the button.
void main() {
  // A live client keeps scheduling work, so `pumpAndSettle` never settles here.
  // These cases drive the event queue directly, the way the other controller
  // cases do.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeHelper helper;
  late FakeNativeHost host;

  setUp(() {
    helper = FakeHelper();
    host = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('registerHelper', 'enabled')
      ..reply('unregisterHelper', 'not_registered')
      ..reply('setMenuWords', null);
  });

  AppController makeController({
    Duration deadline = const Duration(milliseconds: 20),
    String? appVersion,
  }) {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      // Most of these cases never start a helper, and none of them is about how
      // long the cycle is willing to wait for one.
      helperStartDeadline: deadline,
      appVersion: appVersion,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  List<String> methods() => host.calls.map((call) => call.method).toList();

  /// Waits for a cycle nobody awaited. The unasked registration is started and
  /// forgotten on purpose — a window must not hold its own opening for it — so
  /// the case has to watch the flag the cycle raises rather than a future.
  Future<void> untilRegistered(AppController controller) async {
    for (var i = 0; i < 400 && controller.isRegisteringHelper; i += 1) {
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  group('registering without being asked', () {
    /// A first install: nothing is registered, and the person who just opened
    /// saqlume has no reason to know that a background item is what makes it
    /// work. By the owner's word of 2026-09-08 the application does it itself.
    test('a machine with nothing registered is registered at launch', () async {
      host.reply('helperStatus', 'not_registered');
      final controller = makeController(appVersion: '0.1.0');

      await controller.start();
      await untilRegistered(controller);

      expect(
        methods(),
        containsAllInOrder(['unregisterHelper', 'registerHelper']),
      );
    });

    /// The ordinary launch, which is every launch after the first: nothing is
    /// touched. A cycle run for no reason stops the helper it just found
    /// working.
    test('a machine that is already registered is left alone', () async {
      final controller = makeController(appVersion: '0.1.0');

      await controller.start();
      await pumpEventQueue();

      expect(methods(), isNot(contains('registerHelper')));
    });

    /// macOS is holding the item and waiting for the person to allow it. A
    /// second registration cannot move that, and the panel already says in
    /// words what will.
    test('a registration the system is holding is not issued again', () async {
      host.reply('helperStatus', 'requires_approval');
      final controller = makeController(appVersion: '0.1.0');

      await controller.start();
      await pumpEventQueue();

      expect(methods(), isNot(contains('registerHelper')));
    });

    /// A reinstall: the record still points at the bundle that was replaced, and
    /// the helper that answers is the one from before. The versions are what
    /// says so — one number for the application and the helper both, because
    /// they ship together.
    test('a helper of another release is registered again', () async {
      helper.reply('hello', {'version': '0.1.0'});
      final controller = makeController(appVersion: '0.2.0');

      await controller.start();
      await pumpEventQueue();
      helper.publish(snapshotJson());
      await pumpEventQueue();
      // The cycle stops the running helper first and watches the socket rather
      // than believing the reply. Here the socket goes for real.
      await helper.breakConnection();
      await untilRegistered(controller);

      expect(controller.helperVersion, '0.1.0');
      expect(
        methods(),
        containsAllInOrder(['unregisterHelper', 'registerHelper']),
      );
    });

    /// The same release answering is not a reason to touch anything, and
    /// neither is a helper too old to name itself: silence is «cannot tell».
    test(
      'a helper of this release, or one that cannot say, is left alone',
      () async {
        helper.reply('hello', {'version': '0.1.0'});
        final controller = makeController(appVersion: '0.1.0');

        await controller.start();
        await pumpEventQueue();
        helper.publish(snapshotJson());
        await pumpEventQueue();

        expect(methods(), isNot(contains('registerHelper')));
      },
    );
  });

  group('on Linux', () {
    late Directory home;
    late List<List<String>> ran;
    late String windowSaid;

    setUp(() {
      home = Directory.systemTemp.createTempSync('linux-registration');
      ran = [];
      windowSaid = '${home.path}/bundle/saqlume';
      final environment = {
        'HOME': home.path,
        'XDG_DATA_HOME': '${home.path}/share',
      };
      for (final program in [
        '${home.path}/share/saqlume/bin/saqlume-helper',
        '${home.path}/bundle/lib/saqlume-helper',
      ]) {
        File(program)
          ..createSync(recursive: true)
          ..writeAsStringSync('elf');
      }
      NativeControl.linux = LinuxHost(
        places: Places.of(
          environment: environment,
          system: PlacesSystem.linux,
          placesJson: '',
          uid: 1000,
        ),
        environment: environment,
        memory: WindowMemoryFile('${home.path}/window.json'),
        windowProgram: '${home.path}/bundle/saqlume',
        run: (program, arguments) async {
          ran.add([program.split('/').last, ...arguments]);
          final out = switch (arguments.first) {
            'status' => jsonEncode({'state': 'running', 'window': windowSaid}),
            'install' => jsonEncode({'result': 'installed'}),
            _ => jsonEncode({'result': 'uninstalled'}),
          };
          return ProcessResult(1, 0, out, '');
        },
      );
    });

    tearDown(() {
      NativeControl.linux = null;
      home.deleteSync(recursive: true);
    });

    /// `uninstall` takes the hooks, the Telegram token and the MCP entry
    /// with it: a new release goes in by `install` over the running service
    /// alone, and the helper is not asked to stop (task 111).
    test(
      'a new release is installed over the running one, nothing removed',
      () async {
        final controller = makeController();
        await controller.start();
        await pumpEventQueue();
        helper.publish(snapshotJson());
        await pumpEventQueue();

        await controller.registerHelper();

        expect(
          ran.map((command) => command[1]),
          containsAllInOrder(['status', 'install']),
        );
        expect(ran.map((command) => command[1]), isNot(contains('uninstall')));
        expect(
          helper.requests.map((request) => request.type),
          isNot(contains('shutdown')),
        );
      },
    );

    /// The helper was installed by a window built elsewhere: it would refuse
    /// this window's commands, so this window installs it again.
    test(
      'a helper installed by another window is installed again at launch',
      () async {
        windowSaid = '/opt/elsewhere/saqlume';
        helper.reply('hello', {'version': '0.1.0'});
        final controller = makeController(appVersion: '0.1.0');

        await controller.start();
        await pumpEventQueue();
        helper.publish(snapshotJson());
        await pumpEventQueue();
        await untilRegistered(controller);

        expect(
          ran,
          contains(
            equals([
              'saqlume-helper',
              'install',
              '--window',
              '${home.path}/bundle/saqlume',
              '--json',
            ]),
          ),
        );
      },
    );

    test('a helper that knows this window is left alone', () async {
      helper.reply('hello', {'version': '0.1.0'});
      final controller = makeController(appVersion: '0.1.0');

      await controller.start();
      await pumpEventQueue();
      helper.publish(snapshotJson());
      await pumpEventQueue();

      expect(ran.map((command) => command[1]), everyElement('status'));
    });
  });

  test('a live helper is stopped before the registration is replaced', () async {
    final controller = makeController();
    await controller.start();
    await pumpEventQueue();
    helper.publish(snapshotJson());
    await pumpEventQueue();
    expect(controller.isConnected, isTrue);

    final registering = controller.registerHelper();
    await pumpEventQueue();
    // The reply arrives before the process is gone, so the cycle watches the
    // socket rather than believing it. Here the socket goes for real.
    await helper.breakConnection();
    await pumpEventQueue();
    await registering;

    expect(
      helper.requests.map((request) => request.type),
      contains('shutdown'),
    );
    expect(
      host.calls.map((call) => call.method),
      containsAllInOrder(['unregisterHelper', 'registerHelper']),
    );
    // Whether the helper then came up is a different case; nothing here starts
    // one, and this one is about the order of what happens to it.
  });

  test(
    'a helper that left before answering the shutdown did not fail the cycle',
    () async {
      final controller = makeController();
      await controller.start();
      await pumpEventQueue();
      helper.publish(snapshotJson());
      await pumpEventQueue();
      expect(controller.isConnected, isTrue);
      // It obeyed and went. The answer never made it back up the socket — and a
      // helper that left is exactly what this step was asking for.
      helper.leaveInsteadOfAnswering('shutdown');

      await controller.registerHelper();
      await pumpEventQueue();

      expect(
        host.calls.map((call) => call.method),
        containsAllInOrder(['unregisterHelper', 'registerHelper']),
      );
      expect(controller.operationError, isNull);
    },
  );

  /// Registering says the system took the record, not that it will let the
  /// program run — and «waiting for your approval» is an answer, not a failure.
  /// The cycle used to spend both its passes waiting for a helper that cannot
  /// come up, and end by advising the one thing that does not help: press it
  /// again. What does help is already on the screen in its own words.
  test(
    'a registration waiting for approval is not tried a second time',
    () async {
      final controller = makeController();
      host.reply('registerHelper', 'requires_approval');
      helper.acceptsConnections = false;
      await pumpEventQueue();

      await controller.registerHelper();
      await pumpEventQueue();

      expect(
        host.calls
            .map((call) => call.method)
            .where((m) => m == 'registerHelper'),
        hasLength(1),
      );
      expect(
        controller.helperRegistration,
        NativeServiceStatus.requiresApproval,
      );
      expect(controller.operationError, isNull);
    },
  );

  test('a helper that is not answering is not asked to stop', () async {
    final controller = makeController();
    helper.acceptsConnections = false;
    await pumpEventQueue();
    expect(controller.isConnected, isFalse);

    await controller.registerHelper();
    await pumpEventQueue();

    // The common case: the button is pressed precisely because nothing is
    // running. Asking a corpse to stop must not stand between the owner and a
    // working helper.
    expect(
      helper.requests.map((request) => request.type),
      isNot(contains('shutdown')),
    );
    expect(
      host.calls.map((call) => call.method),
      containsAllInOrder(['unregisterHelper', 'registerHelper']),
    );
  });

  /// The cycle exists to replace a helper that is out of date, so it has to
  /// survive one that is too old to know the route it is asked to stop by.
  test(
    'a helper too old to know the stop route does not block the cycle',
    () async {
      final controller = makeController();
      await controller.start();
      await pumpEventQueue();
      helper.publish(snapshotJson());
      await pumpEventQueue();
      helper.refuse(
        'shutdown',
        code: 'unknown_request',
        message: 'no such route',
      );

      await controller.registerHelper();
      await pumpEventQueue();

      expect(
        host.calls.map((call) => call.method),
        containsAllInOrder(['unregisterHelper', 'registerHelper']),
      );
    },
  );

  /// Unregistering returns before the system has invalidated the launch record.
  /// A registration issued in that window reuses the record it was meant to
  /// replace, and the helper is refused by a constraint naming the previous
  /// binary. One pass cannot win that race; the failed attempt is what makes the
  /// second one land on a clean record.
  test('a registration the helper does not survive is tried again', () async {
    final controller = makeController();
    helper.acceptsConnections = false;
    await pumpEventQueue();

    await controller.registerHelper();
    await pumpEventQueue();

    expect(
      host.calls.where((call) => call.method == 'registerHelper').length,
      2,
    );
    // And when even that does not work, it says so rather than reporting the
    // registration it did write as if it were a running helper.
    expect(controller.operationError, contains('did not start'));
  });

  /// The cycle stops the helper and starts one, which breaks the connection and
  /// restores it, and both crossings set refreshes going. With a boolean, the
  /// first refresh to finish declared the panel idle and the button offered
  /// itself again in the middle of the cycle already running it.
  test(
    'an operation finishing mid-cycle does not call the panel idle',
    () async {
      final controller = makeController(deadline: const Duration(seconds: 1));
      helper.acceptsConnections = false;
      await pumpEventQueue();

      final registering = controller.registerHelper();
      await pumpEventQueue();
      // Something else runs to completion while the cycle is still going.
      await controller.refreshRegistrations();

      expect(controller.isRegisteringHelper, isTrue);
      expect(controller.isBusy, isTrue, reason: 'the cycle is still running');

      await registering;
      expect(controller.isBusy, isFalse);
      expect(controller.isRegisteringHelper, isFalse);
    },
  );

  test(
    'a registration that cannot be cleared is not registered over',
    () async {
      host.fail(
        'unregisterHelper',
        PlatformException(code: 'unregistration_failed', message: 'no'),
      );
      final controller = makeController();
      helper.acceptsConnections = false;
      await pumpEventQueue();

      await controller.registerHelper();
      await pumpEventQueue();

      // Registering over a record that is still there recreates the very state
      // this exists to clear, so the cycle stops and says so.
      expect(
        host.calls.map((call) => call.method),
        isNot(contains('registerHelper')),
      );
      expect(controller.operationError, isNotNull);
    },
  );
}
