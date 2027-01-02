import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:saqlume/agents/desk/capture_book.dart';
import 'package:saqlume/agents/desk/consent.dart';
import 'package:saqlume/agents/desk/run_book.dart';
import 'package:saqlume/agents/desk/run_journal.dart';
import 'package:saqlume/agents/desk/screen_capture.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/app/fallback_agents.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/mcp/claude_mcp_registration.dart';
import 'package:saqlume/core/model/adb_facts.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/device_lease.dart';
import 'package:saqlume/core/model/helper_setting.dart';
import 'package:saqlume/core/model/hook_state.dart';
import 'package:saqlume/core/model/host_sample.dart';
import 'package:saqlume/core/model/ios_facts.dart';
import 'package:saqlume/core/model/pending_picker.dart';
import 'package:saqlume/core/model/routine_event.dart';
import 'package:saqlume/core/model/rule_catalogue.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/model/snapshot.dart';
import 'package:saqlume/core/model/stop.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/launch/launching_row.dart';
import 'package:saqlume/tracker/tracker_model.dart';

import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/hand_ticker.dart';
import '../support/snapshot_fixtures.dart';

/// The banner of task 7's review nobody is left to run, as its window named
/// it (task 390).
final _stuckReview =
    'review:${trackerTabPath('/p', TrackerNumber(7))}@r7@'
    '${DateTime.parse('2026-12-17T15:40:00+05:00').millisecondsSinceEpoch}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The window's localizations load the formats of its dates; a banner of
  // an overdue periodic task says its time with them.
  setUpAll(initializeDateFormatting);

  late FakeHelper helper;
  late FakeNativeHost host;

  setUp(() {
    helper = FakeHelper();
    host = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  AppController controllerAt(
    DateTime now, {
    Future<String?> Function()? findCodex,
    ValueListenable<WindowValues>? values,
  }) {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => now,
      findCodex: findCodex,
      values: values,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  Future<AppController> connected({
    DateTime? now,
    Future<String?> Function()? findCodex,
    ValueListenable<WindowValues>? values,
  }) async {
    final controller = controllerAt(
      now ?? DateTime.parse(fixedCapturedAt),
      findCodex: findCodex,
      values: values,
    );
    await controller.start();
    await pumpEventQueue();
    return controller;
  }

  test('a refusal adb has a code for is said in the owner\'s words', () async {
    helper.refuse(
      'connect_device_at_address',
      code: 'adb_policy_blocked',
      // The literal the helper sends as a fallback. The panel must not show
      // this one: it has its own sentence, and it names the cure.
      message: 'macOS keeps this adb server off the local network.',
    );
    final controller = await connected();

    expect(
      await controller.connectDeviceAtAddress('192.168.14.184:5555'),
      isFalse,
    );
    // In the block rather than in a banner: the panel has no banner, and this
    // press was made in the panel.
    expect(
      controller.adbProblems['192.168.14.184:5555'],
      contains('Terminal.app'),
      reason: 'the code carries the cure, the literal does not',
    );
  });

  /// The helper's list of refusals is closed, and every word on it has a
  /// sentence here. A word without one falls back to the helper's English
  /// literal — which is how a phone that had simply left the network would
  /// have been told to the owner in a language he did not choose.
  test('every adb refusal the helper can send has a sentence here', () async {
    final fixture = jsonDecode(
      File('protocol/fixtures/adb-action-failures.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final codes = (fixture['failures']! as List<Object?>).cast<String>();
    final controller = await connected();

    for (final code in codes) {
      helper.refuse(
        'connect_device_at_address',
        code: code,
        message: 'LITERAL',
      );
      await controller.connectDeviceAtAddress('192.168.15.157:5555');
      expect(
        controller.adbProblems['192.168.15.157:5555'],
        isNot('LITERAL'),
        reason: code,
      );
    }
  });

  /// What stood under a phone in a Russian panel on 2026-09-24: «The saqlume
  /// helper disconnected» — the exception's own English, for the log.
  test(
    'a press the helper left unanswered is said in the app\'s words',
    () async {
      helper.leaveInsteadOfAnswering('connect_device_at_address');
      final controller = await connected();

      expect(
        await controller.connectDeviceAtAddress('192.168.15.157:5555'),
        isFalse,
      );

      final said = controller.adbProblems['192.168.15.157:5555'];
      expect(said, isNot(contains('saqlume helper disconnected')));
      expect(said, contains('Repeat the action'));
    },
  );

  /// Two phones of one model stood in the block when the owner met this, and a
  /// sentence at the top of it could have been about either.
  test('a refusal remembers which row was pressed', () async {
    helper.refuse(
      'connect_device_at_address',
      code: 'adb_phone_unreachable',
      message: 'Nothing on the network answers at that address.',
    );
    final controller = await connected();

    await controller.connectDeviceAtAddress('192.168.15.157:5555');

    expect(controller.adbProblems.keys, ['192.168.15.157:5555']);
  });

  Map<String, Object?> remembered(String address, String serial) => {
    'serial': serial,
    'address': address,
    'model': 'SM_A556E',
    'remembered_at': '2026-09-22T05:11:36.766Z',
  };

  Map<String, Object?> onCable(String serial) => {
    'serial': serial,
    'state': 'device',
    'link': 'usb',
    'model': 'SM_A556E',
    'phone_serial': serial,
  };

  Map<String, Object?> onNetwork(String address, String serial) => {
    'serial': address,
    'state': 'device',
    'link': 'network',
    'model': 'SM_A556E',
    'address': address,
    'phone_serial': serial,
  };

  Map<String, Object?> adbSaw({
    List<Map<String, Object?>> devices = const [],
    List<Map<String, Object?>> remembered = const [],
  }) => {
    'server': {'live': true, 'version': 41},
    'devices': devices,
    'remembered': remembered,
  };

  /// What the owner met on 2026-09-25 at 14:32 — «нужна ли она вообще после
  /// того, как я спешно подключился по кабелю?». The press on the address said
  /// the phone was not there; he plugged the cable in, and the address left
  /// the list the way a phone on the cable makes it. The sentence answered a
  /// press on a row that is gone, about a phone that is here.
  test('a refusal goes once the row it was pressed on has gone', () async {
    helper.reply(
      'describe_adb',
      adbSaw(remembered: [remembered('192.168.15.157:5555', 'RZCXC0LYZ8Y')]),
    );
    helper.refuse(
      'connect_device_at_address',
      code: 'adb_phone_unreachable',
      message: 'Nothing on the network answers at that address.',
    );
    final controller = await connected();
    await controller.refreshAdb();
    await controller.connectDeviceAtAddress('192.168.15.157:5555');
    await controller.refreshAdb();
    expect(controller.adbProblems.keys, [
      '192.168.15.157:5555',
    ], reason: 'the address still stands, and the sentence under it');

    helper.reply('describe_adb', adbSaw(devices: [onCable('RZCXC0LYZ8Y')]));
    await controller.refreshAdb();

    expect(controller.adbProblems, isEmpty);
  });

  /// The same, in the other order: the cable in while the press on the address
  /// still waited. Its answer comes about a row the list no longer has, and
  /// the block would put it at the top until the next answer took it away.
  test('a refusal about a row gone while it waited is not said', () async {
    helper.reply(
      'describe_adb',
      adbSaw(remembered: [remembered('192.168.15.157:5555', 'RZCXC0LYZ8Y')]),
    );
    helper.refuse(
      'connect_device_at_address',
      code: 'adb_phone_unreachable',
      message: 'Nothing on the network answers at that address.',
    );
    final controller = await connected();
    await controller.refreshAdb();
    helper.hold('connect_device_at_address');

    final press = controller.connectDeviceAtAddress('192.168.15.157:5555');
    await pumpEventQueue();
    helper.reply('describe_adb', adbSaw(devices: [onCable('RZCXC0LYZ8Y')]));
    await controller.refreshAdb();
    final said = <List<String>>[];
    controller.addListener(
      () => said.add(controller.adbProblems.keys.toList()),
    );
    helper.letGo('connect_device_at_address');
    await press;

    expect(said, isNotEmpty);
    expect(said, everyElement(isEmpty));
  });

  /// The server keeps trying an address for 75 s, and the press stops waiting
  /// at twelve. A phone that answers after that stands on the network under
  /// the very name the remembered row went by — and a sentence kept by that
  /// name would say, beside a live phone, that nothing answers there.
  test(
    'a refusal goes once the phone answers at the address after all',
    () async {
      helper.reply(
        'describe_adb',
        adbSaw(remembered: [remembered('192.168.15.157:5555', 'RZCXC0LYZ8Y')]),
      );
      helper.refuse(
        'connect_device_at_address',
        code: 'adb_phone_unreachable',
        message: 'Nothing on the network answers at that address.',
      );
      final controller = await connected();
      await controller.refreshAdb();
      await controller.connectDeviceAtAddress('192.168.15.157:5555');

      helper.reply(
        'describe_adb',
        adbSaw(devices: [onNetwork('192.168.15.157:5555', 'RZCXC0LYZ8Y')]),
      );
      await controller.refreshAdb();

      expect(controller.adbProblems, isEmpty);
    },
  );

  test('a refusal on the cable goes with the cable', () async {
    helper.reply('describe_adb', adbSaw(devices: [onCable('RZCXC0LYZ8Y')]));
    helper.refuse(
      'connect_device_over_wifi',
      code: 'adb_address_unknown',
      message: 'The phone has no Wi-Fi address to connect to.',
    );
    final controller = await connected();
    await controller.refreshAdb();
    await controller.connectDeviceOverWifi('RZCXC0LYZ8Y');
    expect(controller.adbProblems.keys, ['RZCXC0LYZ8Y']);

    helper.reply('describe_adb', adbSaw());
    await controller.refreshAdb();

    expect(controller.adbProblems, isEmpty);
  });

  const iPhoneUdid = '00008110-001600DE0E0B801E';

  Map<String, Object?> iosSaw({
    List<Map<String, Object?>> devices = const [],
    List<Map<String, Object?>> remembered = const [],
  }) => {'devices': devices, 'remembered': remembered};

  /// By the owner's word of 2026-09-25: an iPhone that is not attached stays
  /// in the block, and one he has finished with goes by a press. The list it
  /// stood in is asked again at once, so the row goes with the answer rather
  /// than three seconds later.
  test('forgetting an iPhone asks the helper and then the iOS list', () async {
    helper.reply(
      'describe_ios',
      iosSaw(
        remembered: [
          {'udid': iPhoneUdid, 'name': 'iPhone (nashol)'},
        ],
      ),
    );
    final controller = await connected();
    await controller.refreshIos();
    expect(controller.ios.remembered.map((phone) => phone.udid), [iPhoneUdid]);
    helper.reply('describe_ios', iosSaw());

    expect(await controller.forgetIosDevice(iPhoneUdid), isTrue);

    final sent = helper.requests.map((request) => request.type).toList();
    expect(sent.sublist(sent.lastIndexOf('forget_ios_device')), [
      'forget_ios_device',
      'describe_ios',
    ]);
    expect(
      helper.requests
          .lastWhere((request) => request.type == 'forget_ios_device')
          .payload,
      {'udid': iPhoneUdid},
    );
    expect(controller.ios.remembered, isEmpty);
    expect(controller.adbProblems, isEmpty);
  });

  /// A lease is a row in the helper's own database: the press asks for it by
  /// the phone's own name and asks neither adb nor `usbmuxd` anything after
  /// it — the helper publishes the lease in its next snapshot. See
  /// `docs/records/2026-11-04-device-lease-design.md`, «Панель».
  test(
    'taking and releasing a phone asks the helper and nothing else',
    () async {
      helper
        ..reply('set_device_lease', {
          'result': 'taken',
          'device': 'R5CX61HDS1H',
        })
        ..reply('drop_device_lease', {'result': 'dropped'});
      final controller = await connected();
      final before = helper.requests.length;

      expect(
        await controller.setDeviceLease('R5CX61HDS1H', row: 'R5CX61HDS1H'),
        isTrue,
      );
      expect(
        await controller.dropDeviceLease(iPhoneUdid, row: 'ios-$iPhoneUdid'),
        isTrue,
      );
      await pumpEventQueue();

      final sent = [
        for (final request in helper.requests.sublist(before))
          if (request.type != 'snapshot' && request.type != 'subscribe')
            request,
      ];
      expect(sent.map((request) => request.type), [
        'set_device_lease',
        'drop_device_lease',
      ]);
      expect(sent.first.payload, {'device': 'R5CX61HDS1H'});
      expect(sent.last.payload, {'device': iPhoneUdid});
      expect(controller.adbProblems, isEmpty);
    },
  );

  /// The press on an emulator's card goes to the window, which brings it
  /// forward: see `docs/records/2026-11-05-emulator-window-design.md`.
  test('showing a running emulator asks the window and nothing else', () async {
    helper.reply('describe_adb', {
      ...adbSaw(
        devices: [
          {
            'serial': 'emulator-5554',
            'state': 'device',
            'link': 'other',
            'avd_name': 'Pixel_4',
            'avd_window': true,
          },
        ],
      ),
      'avds': ['Pixel_4'],
    });
    host.reply('showEmulator', 'shown');
    final controller = await connected();
    await controller.refreshAdb();
    final before = helper.requests.length;

    expect(
      await controller.showEmulator('Pixel_4', row: 'emulator-5554'),
      isTrue,
    );

    expect(host.calls.last.method, 'showEmulator');
    expect(host.calls.last.arguments, {'avd': 'Pixel_4'});
    expect(helper.requests.sublist(before), isEmpty);
    expect(controller.adbUnderWay('emulator-5554'), isNull);
    expect(controller.adbProblems, isEmpty);
  });

  /// A started emulator takes most of a minute to boot, and a button
  /// pressable meanwhile starts a second one: the press stays under way until
  /// adb lists the emulator, 90 seconds at most.
  test('a started emulator is under way until adb lists it', () async {
    final beats = <(Duration, void Function())>[];
    var stopped = 0;
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: (period, tick) {
        beats.add((period, tick));
        return () => stopped++;
      },
    );
    addTearDown(controller.dispose);
    helper.reply('describe_adb', {
      ...adbSaw(),
      'avds': ['Pixel_4'],
    });
    host
      ..reply('showEmulator', 'started')
      ..hold('showEmulator');
    await controller.start();
    await pumpEventQueue();
    await controller.refreshAdb();
    final row = avdRowKey('Pixel_4');

    final answered = controller.showEmulator('Pixel_4', row: row);
    await pumpEventQueue();
    expect(controller.adbUnderWay(row), AdbPress.startEmulator);
    host.letGo('showEmulator');
    expect(await answered, isTrue);
    expect(controller.adbUnderWay(row), AdbPress.startEmulator);
    final (period, _) = beats.single;
    expect(period, const Duration(seconds: 90));

    helper.reply('describe_adb', {
      ...adbSaw(
        devices: [
          {
            'serial': 'emulator-5554',
            'state': 'device',
            'link': 'other',
            'avd_name': 'Pixel_4',
          },
        ],
      ),
      'avds': ['Pixel_4'],
    });
    await controller.refreshAdb();

    expect(controller.adbUnderWay(row), isNull);
    expect(stopped, 1);
    expect(controller.adbProblems, isEmpty);
  });

  test(
    'an emulator adb never lists is said so after devices.start_wait',
    () async {
      final beats = <(Duration, void Function())>[];
      final values = ValueNotifier(
        WindowValues.fromJson({'devices.start_wait': 45})!,
      );
      addTearDown(values.dispose);
      final controller = AppController(
        values: values,
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => DateTime.parse(fixedCapturedAt),
        ticker: (period, tick) {
          beats.add((period, tick));
          return () {};
        },
      );
      addTearDown(controller.dispose);
      helper.reply('describe_adb', {
        ...adbSaw(),
        'avds': ['Pixel_4'],
      });
      host.reply('showEmulator', 'started');
      await controller.start();
      await pumpEventQueue();
      await controller.refreshAdb();
      final row = avdRowKey('Pixel_4');

      await controller.showEmulator('Pixel_4', row: row);
      final (wait, tick) = beats.single;
      expect(wait, const Duration(seconds: 45));
      tick();

      expect(controller.adbUnderWay(row), isNull);
      expect(
        controller.adbProblems[row],
        'The emulator has not shown up in adb for 45 seconds',
      );
    },
  );

  test('what the window could not do is said under the row', () async {
    helper.reply('describe_adb', {
      ...adbSaw(),
      'avds': ['Pixel_4'],
    });
    final controller = await connected();
    await controller.refreshAdb();
    final row = avdRowKey('Pixel_4');

    host.reply('showEmulator', 'no_emulator');
    expect(await controller.showEmulator('Pixel_4', row: row), isFalse);
    expect(controller.adbProblems[row], contains('Android SDK'));
    expect(controller.adbUnderWay(row), isNull);

    host.reply('showEmulator', 'no_window');
    expect(await controller.showEmulator('Pixel_4', row: row), isFalse);
    expect(controller.adbProblems[row], contains('without a window'));

    host.reply('showEmulator', 'failed');
    expect(await controller.showEmulator('Pixel_4', row: row), isFalse);
    expect(controller.adbProblems[row], contains('did not start'));
  });

  /// A simulator as `describe_ios` lists it.
  Map<String, Object?> simulatorSaw({required bool booted}) => {
    ...iosSaw(),
    'simulators': [
      {
        'udid': 'SEVENTEEN',
        'name': 'iPhone 17',
        'system_version': '26.5',
        'booted': booted,
      },
    ],
  };

  /// The press on a booted simulator's row goes to the window, which brings
  /// it forward in Simulator: see
  /// `docs/records/2026-11-06-simulator-lease-design.md`.
  test('showing a booted simulator asks the window and nothing else', () async {
    helper.reply('describe_ios', simulatorSaw(booted: true));
    host.reply('showSimulator', 'shown');
    final controller = await connected();
    await controller.refreshIos();
    final before = helper.requests.length;
    final row = simulatorRowKey('SEVENTEEN');

    expect(await controller.showSimulator('SEVENTEEN', row: row), isTrue);

    expect(host.calls.last.method, 'showSimulator');
    expect(host.calls.last.arguments, {'udid': 'SEVENTEEN'});
    expect(helper.requests.sublist(before), isEmpty);
    expect(controller.adbUnderWay(row), isNull);
    expect(controller.adbProblems, isEmpty);
  });

  test('a started simulator is under way until it is booted', () async {
    final beats = <(Duration, void Function())>[];
    var stopped = 0;
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: (period, tick) {
        beats.add((period, tick));
        return () => stopped++;
      },
    );
    addTearDown(controller.dispose);
    helper.reply('describe_ios', simulatorSaw(booted: false));
    host
      ..reply('showSimulator', 'started')
      ..hold('showSimulator');
    await controller.start();
    await pumpEventQueue();
    await controller.refreshIos();
    final row = simulatorRowKey('SEVENTEEN');

    final answered = controller.showSimulator('SEVENTEEN', row: row);
    await pumpEventQueue();
    expect(controller.adbUnderWay(row), AdbPress.startSimulator);
    host.letGo('showSimulator');
    expect(await answered, isTrue);
    expect(controller.adbUnderWay(row), AdbPress.startSimulator);
    final (period, _) = beats.single;
    expect(period, const Duration(seconds: 90));

    helper.reply('describe_ios', simulatorSaw(booted: true));
    await controller.refreshIos();

    expect(controller.adbUnderWay(row), isNull);
    expect(stopped, 1);
    expect(controller.adbProblems, isEmpty);
  });

  test('a press on a starting simulator shows it and ends the wait', () async {
    final beats = <(Duration, void Function())>[];
    var stopped = 0;
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: (period, tick) {
        beats.add((period, tick));
        return () => stopped++;
      },
    );
    addTearDown(controller.dispose);
    helper.reply('describe_ios', simulatorSaw(booted: false));
    host.reply('showSimulator', 'started');
    await controller.start();
    await pumpEventQueue();
    await controller.refreshIos();
    final row = simulatorRowKey('SEVENTEEN');
    await controller.showSimulator('SEVENTEEN', row: row);

    host.reply('showSimulator', 'shown');
    expect(await controller.showSimulator('SEVENTEEN', row: row), isTrue);
    final (_, tick) = beats.single;
    tick();

    expect(controller.adbUnderWay(row), isNull);
    expect(stopped, 1);
    expect(controller.adbProblems, isEmpty);
  });

  test('a simulator that never boots is said so after 90 s', () async {
    final beats = <(Duration, void Function())>[];
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: (period, tick) {
        beats.add((period, tick));
        return () {};
      },
    );
    addTearDown(controller.dispose);
    helper.reply('describe_ios', simulatorSaw(booted: false));
    host.reply('showSimulator', 'started');
    await controller.start();
    await pumpEventQueue();
    await controller.refreshIos();
    final row = simulatorRowKey('SEVENTEEN');

    await controller.showSimulator('SEVENTEEN', row: row);
    final (_, tick) = beats.single;
    tick();

    expect(controller.adbUnderWay(row), isNull);
    expect(controller.adbProblems[row], startsWith('The simulator has not'));
  });

  test('what the window could not do to a simulator is said', () async {
    helper.reply('describe_ios', simulatorSaw(booted: false));
    final controller = await connected();
    await controller.refreshIos();
    final row = simulatorRowKey('SEVENTEEN');

    host.reply('showSimulator', 'no_simulator');
    expect(await controller.showSimulator('SEVENTEEN', row: row), isFalse);
    expect(controller.adbProblems[row], contains('Xcode'));
    expect(controller.adbUnderWay(row), isNull);

    host.reply('showSimulator', 'failed');
    expect(await controller.showSimulator('SEVENTEEN', row: row), isFalse);
    expect(controller.adbProblems[row], contains('did not start'));

    host.reply('showSimulator', 'refused');
    expect(await controller.showSimulator('SEVENTEEN', row: row), isFalse);
    expect(controller.adbProblems[row], contains('UDID'));
  });

  /// The answer alone leaves the row's lock as it was: the lease is drawn from
  /// the snapshot the helper publishes after it. A button pressable again in
  /// between is pressed twice, so the press stays under way until then.
  /// The owner's two presses on a phone a session holds: take it now, or
  /// let the session finish first. See
  /// `docs/records/2026-11-06-lease-handover-design.md`.
  test(
    'seizing and handing over a phone ask the helper and nothing else',
    () async {
      helper
        ..reply('seize_device_lease', {
          'result': 'taken',
          'device': 'R5CX61HDS1H',
          'notice': 'Saqlume: the owner took the phone',
          'notice_vendor': 'claude',
          'notice_session_id': 'conv-a',
          'notice_process': {'pid': 41, 'start_time': 1765180800000123},
        })
        ..reply('hand_over_device_lease', {
          'result': 'handing_over',
          'device': 'R5CX61HDS1H',
          'notice': 'Saqlume: the owner needs the phone back',
        });
      final controller = await connected();
      final before = helper.requests.length;

      // What the session was told comes back, for the panel to type, and
      // whose box it waits in: of which process, too (task 179).
      expect(
        await controller.seizeDeviceLease('R5CX61HDS1H', row: 'R5CX61HDS1H'),
        (
          notice: 'Saqlume: the owner took the phone',
          to: (
            vendor: 'claude',
            sessionId: 'conv-a',
            process: const TrackerProcess(pid: 41, startTime: 1765180800000123),
          ),
        ),
      );
      expect(controller.adbUnderWay('R5CX61HDS1H'), AdbPress.takeLease);
      expect(
        await controller.handOverDeviceLease(
          'R5CX61HDS1H',
          row: 'R5CX61HDS1H',
          to: HandoverTarget.owner,
        ),
        (notice: 'Saqlume: the owner needs the phone back', to: null),
      );
      expect(controller.adbUnderWay('R5CX61HDS1H'), AdbPress.handOverLease);
      helper.reply('hand_over_device_lease', {
        'result': 'handing_over',
        'device': iPhoneUdid,
      });
      expect(
        await controller.handOverDeviceLease(
          iPhoneUdid,
          row: 'ios-$iPhoneUdid',
          to: HandoverTarget.queue,
        ),
        isNull,
        reason: 'nobody was told',
      );

      final sent = [
        for (final request in helper.requests.sublist(before))
          if (request.type != 'snapshot' && request.type != 'subscribe')
            request,
      ];
      expect(sent.map((request) => request.payload), [
        {'device': 'R5CX61HDS1H'},
        {'device': 'R5CX61HDS1H', 'to': 'owner'},
        {'device': iPhoneUdid, 'to': 'queue'},
      ]);
      expect(sent.map((request) => request.type), [
        'seize_device_lease',
        'hand_over_device_lease',
        'hand_over_device_lease',
      ]);
      expect(controller.adbProblems, isEmpty);
    },
  );

  /// The window borrows the note of a phone given from the queue, to type
  /// it into the session's console, and says whether it went (task 468).
  test('the note of a grant is borrowed, let go and given back', () async {
    helper.reply('grant_notice_take', {
      'device': 'sim-1',
      'notice': {'id': 'n1', 'text': 'Saqlume: it is yours'},
    });
    final controller = await connected();
    final before = helper.requests.length;
    final asked = controller.grantNoticeTake;

    expect(
      await asked(
        'sim-1',
        vendor: 'claude',
        sessionId: 'conv-b',
        process: const TrackerProcess(pid: 7, startTime: 5),
      ),
      (note: (id: 'n1', text: 'Saqlume: it is yours'), lent: false),
    );
    helper.reply('grant_notice_take', {'device': 'sim-1', 'lent': true});
    expect(await asked('sim-1', vendor: 'codex', sessionId: 'thread-c'), (
      note: null,
      lent: true,
    ));
    helper.reply('grant_notice_take', {'device': 'sim-1'});
    expect(
      await asked('sim-1', vendor: 'codex', sessionId: 'thread-c', again: true),
      (note: null, lent: false),
    );
    await controller.grantNoticeDone('n1');
    await controller.grantNoticeReturn('n2');

    final sent = [
      for (final request in helper.requests.sublist(before))
        if (request.type.startsWith('grant_notice_'))
          (request.type, request.payload),
    ];
    expect(sent.map((each) => each.$1), [
      'grant_notice_take',
      'grant_notice_take',
      'grant_notice_take',
      'grant_notice_done',
      'grant_notice_return',
    ]);
    expect(sent[1].$2.containsKey('again'), isFalse);
    expect(sent[2].$2['again'], isTrue);
    expect(sent.first.$2, {
      'device': 'sim-1',
      'vendor': 'claude',
      'session_id': 'conv-b',
      'process': {'pid': 7, 'start_time': 5},
    });
    expect(sent[1].$2, {
      'device': 'sim-1',
      'vendor': 'codex',
      'session_id': 'thread-c',
    });
    expect(sent[3].$2, {'id': 'n1'});
    expect(sent[4].$2, {'id': 'n2'});
  });

  /// Its owner stopped it: it does not go on by itself after its error
  /// (the review of task 642, finding 1).
  test('a session stopped waits for the end of its error no more', () async {
    helper.reply('end_session_wait', <String, Object?>{});
    final controller = await connected();
    final before = helper.requests.length;
    AgentSession row(Map<String, Object?> more) => AgentSession.fromJson({
      ...agentSessionJson(vendor: 'claude', conversationId: 'conv-b'),
      ...more,
    });
    await controller.endSessionWait(null);
    await controller.endSessionWait(row({}));
    helper.refuse(
      'end_session_wait',
      code: 'unknown_type',
      message: 'No such request.',
    );
    await controller.endSessionWait(
      row({
        'resuming': {'episode': 'e1', 'why': 'limit'},
      }),
    );
    expect(
      [
        for (final request in helper.requests.sublist(before))
          if (request.type == 'end_session_wait') request.payload,
      ],
      [
        for (var i = 0; i < 2; i++)
          {'vendor': 'claude', 'session_id': 'conv-b'},
      ],
    );
  });

  /// A session the window ends for good leaves the queues for phones (task
  /// 480); a helper that refuses is not waited on.
  test('a session over is taken out of the queues', () async {
    helper.reply('leave_device_queues', <String, Object?>{});
    final controller = await connected();
    final before = helper.requests.length;
    await controller.leaveDeviceQueues(
      vendor: 'claude',
      sessionId: 'conv-b',
      process: const TrackerProcess(pid: 7, startTime: 5),
    );
    helper.refuse(
      'leave_device_queues',
      code: 'unknown_type',
      message: 'No such request.',
    );
    await controller.leaveDeviceQueues(vendor: 'codex', sessionId: 'thread-c');
    expect(
      [
        for (final request in helper.requests.sublist(before))
          if (request.type == 'leave_device_queues') request.payload,
      ],
      [
        {
          'vendor': 'claude',
          'session_id': 'conv-b',
          'process': {'pid': 7, 'start_time': 5},
        },
        {'vendor': 'codex', 'session_id': 'thread-c'},
      ],
    );
  });

  test('a refused note of a grant reaches the caller', () async {
    helper.refuse(
      'grant_notice_take',
      code: 'owner_only',
      message: 'Only the owner may do this.',
    );
    final controller = await connected();
    await expectLater(
      controller.grantNoticeTake(
        'sim-1',
        vendor: 'claude',
        sessionId: 'conv-b',
      ),
      throwsA(isA<HelperProtocolException>()),
    );
  });

  /// The panel types the owner's word about a phone into the session's
  /// console, and the helper takes the same note out of its box (task 48).
  test(
    "the note of the owner's word is asked of the helper and put back",
    () async {
      helper.reply('take_lease_notice', {
        'device': 'sim-1',
        'notice': 'Saqlume: the owner took the phone sim-1',
      });
      final controller = await connected();
      final before = helper.requests.length;

      expect(
        await controller.takeLeaseNotice(
          'sim-1',
          vendor: 'claude',
          sessionId: 'conv-b',
        ),
        'Saqlume: the owner took the phone sim-1',
      );
      helper.reply('take_lease_notice', {'device': 'sim-1'});
      expect(
        await controller.takeLeaseNotice(
          'sim-1',
          vendor: 'codex',
          sessionId: 'thread-c',
          back: 'Saqlume: the owner took the phone sim-1',
        ),
        isNull,
      );

      final sent = [
        for (final request in helper.requests.sublist(before))
          if (request.type == 'take_lease_notice') request.payload,
      ];
      expect(sent, [
        {'device': 'sim-1', 'vendor': 'claude', 'session_id': 'conv-b'},
        {
          'device': 'sim-1',
          'vendor': 'codex',
          'session_id': 'thread-c',
          'back': 'Saqlume: the owner took the phone sim-1',
        },
      ]);
    },
  );

  /// The window borrows a sleeping holder's notes from the helper's box to
  /// type them into the console it woke, says which went, and gives back
  /// what the console dropped, each by its id (task 277).
  test(
    "a sleeping holder's notes are borrowed, let go and given back",
    () async {
      helper.reply('tracker_notes_take', {
        'notes': [
          {'id': 'n1', 'text': 'Saqlume: a word on task 4'},
          'Saqlume: a bare text',
          {'id': '', 'text': 'Saqlume: no id'},
          {'id': 'n3'},
          {'id': 'n2', 'text': 'Saqlume: task 4 accepted'},
        ],
      });
      final controller = await connected();
      final before = helper.requests.length;

      expect(await controller.trackerNotesTake('claude conv-b'), [
        (id: 'n1', text: 'Saqlume: a word on task 4'),
        (id: 'n2', text: 'Saqlume: task 4 accepted'),
      ], reason: 'what is not a note with its id and text is left out');
      helper.reply('tracker_notes_take', {});
      expect(
        await controller.trackerNotesTake('codex thread-c'),
        isEmpty,
        reason: 'an answer with no notes is none',
      );
      await controller.trackerNotesDone('claude conv-b', ['n1']);
      await controller.trackerNotesReturn('claude conv-b', ['n2']);

      final sent = [
        for (final request in helper.requests.sublist(before))
          if (request.type.startsWith('tracker_notes_')) request,
      ];
      expect(sent.map((request) => request.type), [
        'tracker_notes_take',
        'tracker_notes_take',
        'tracker_notes_done',
        'tracker_notes_return',
      ]);
      expect(sent.map((request) => request.payload), [
        {'holder': 'claude conv-b'},
        {'holder': 'codex thread-c'},
        {
          'holder': 'claude conv-b',
          'ids': ['n1'],
        },
        {
          'holder': 'claude conv-b',
          'ids': ['n2'],
        },
      ]);
    },
  );

  test('a refused take of notes reaches the caller', () async {
    helper.refuse(
      'tracker_notes_take',
      code: 'unknown_route',
      message: 'No such route.',
    );
    final controller = await connected();
    await expectLater(
      controller.trackerNotesTake('claude conv-b'),
      throwsA(isA<HelperProtocolException>()),
    );
  });

  test('a refused note leaves nothing to type', () async {
    helper.refuse(
      'take_lease_notice',
      code: 'owner_only',
      message: 'Only the owner may do this.',
    );
    final controller = await connected();
    expect(
      await controller.takeLeaseNotice(
        'sim-1',
        vendor: 'claude',
        sessionId: 'conv-b',
      ),
      isNull,
    );
  });

  /// A hand-over of a phone nobody held changed nothing: no snapshot comes.
  test('a hand-over of a free phone stands again at once', () async {
    helper.reply('hand_over_device_lease', {'result': 'dropped'});
    final controller = await connected();

    expect(
      await controller.handOverDeviceLease(
        'R5CX61HDS1H',
        row: 'R5CX61HDS1H',
        to: HandoverTarget.queue,
      ),
      isNull,
    );
    expect(controller.adbUnderWay('R5CX61HDS1H'), isNull);
  });

  test('a lease press stays under way until the snapshot after it', () async {
    helper
      ..reply('drop_device_lease', {
        'result': 'dropped',
        'device': 'R5CX61HDS1H',
      })
      ..hold('drop_device_lease');
    final controller = await connected();
    const row = '192.168.14.184:5555';

    final answered = controller.dropDeviceLease('R5CX61HDS1H', row: row);
    await pumpEventQueue();
    expect(controller.adbUnderWay(row), AdbPress.releaseLease);
    expect(controller.adbUnderWay('R5CX61HDS1H'), isNull);

    helper.letGo('drop_device_lease');
    expect(await answered, isTrue);
    expect(
      controller.adbUnderWay(row),
      AdbPress.releaseLease,
      reason: 'answered, and the lock still stands on the row',
    );

    helper.publish(snapshotJson());
    await pumpEventQueue();
    expect(controller.adbUnderWay(row), isNull);
  });

  /// An answer that changed nothing is published by nobody: a phone a session
  /// took first, the owner's own lease a waiting session keeps at its end, a
  /// release of a lease there was not. With monitoring off no cycle publishes
  /// anything either, so the press stands again at once.
  test('a lease press that changed nothing stands again at once', () async {
    helper
      ..reply('set_device_lease', {'result': 'held', 'device': 'R5CX61HDS1H'})
      ..reply('drop_device_lease', {'result': 'dropped'});
    final controller = await connected();

    expect(
      await controller.setDeviceLease('R5CX61HDS1H', row: 'R5CX61HDS1H'),
      isTrue,
    );
    expect(controller.adbUnderWay('R5CX61HDS1H'), isNull);
    expect(controller.adbProblems['R5CX61HDS1H'], startsWith('Already held'));

    helper.reply('set_device_lease', {
      'result': 'kept',
      'device': 'R5CX61HDS1H',
    });
    expect(
      await controller.setDeviceLease('R5CX61HDS1H', row: 'R5CX61HDS1H'),
      isTrue,
    );
    expect(controller.adbUnderWay('R5CX61HDS1H'), isNull);
    expect(controller.adbProblems['R5CX61HDS1H'], isNull);

    expect(
      await controller.dropDeviceLease(iPhoneUdid, row: 'ios-$iPhoneUdid'),
      isTrue,
    );
    expect(controller.adbUnderWay('ios-$iPhoneUdid'), isNull);
  });

  /// A lease that changed is published at once; a helper gone between the
  /// answer and the publishing publishes nothing, and the button must not
  /// rest for good.
  test('an answered lease press waits for its snapshot 5 s at most', () async {
    final beats = <(Duration, void Function())>[];
    var stopped = 0;
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: (period, tick) {
        beats.add((period, tick));
        return () => stopped++;
      },
    );
    addTearDown(controller.dispose);
    helper.reply('set_device_lease', {
      'result': 'taken',
      'device': 'R5CX61HDS1H',
    });
    await controller.start();
    await pumpEventQueue();

    expect(
      await controller.setDeviceLease('R5CX61HDS1H', row: 'R5CX61HDS1H'),
      isTrue,
    );
    expect(controller.adbUnderWay('R5CX61HDS1H'), AdbPress.takeLease);
    final (period, tick) = beats.single;
    expect(period, const Duration(seconds: 5));

    tick();
    expect(controller.adbUnderWay('R5CX61HDS1H'), isNull);
    expect(stopped, 1, reason: 'the limit is a beat once, not a clock');

    // And a snapshot in time stops the limit instead.
    await controller.setDeviceLease('R5CX61HDS1H', row: 'R5CX61HDS1H');
    expect(beats, hasLength(2));
    helper.publish(snapshotJson());
    await pumpEventQueue();
    expect(controller.adbUnderWay('R5CX61HDS1H'), isNull);
    expect(stopped, 2);
  });

  /// A refusal waits for nothing: no lease changed, so no snapshot will say
  /// anything new about it.
  test('a refused lease press stands again at once', () async {
    helper.refuse(
      'set_device_lease',
      code: 'no_such_device',
      message: 'LITERAL',
    );
    final controller = await connected();

    expect(
      await controller.setDeviceLease('R5CX61HDS1H', row: 'R5CX61HDS1H'),
      isFalse,
    );
    expect(controller.adbUnderWay('R5CX61HDS1H'), isNull);
  });

  /// The panel has no banner: a refusal stands under the phone, as the other
  /// presses' do — by the name the row's presses go by, which for a phone on
  /// the network is its address and for an iPhone its row's name, not the
  /// phone's own — and the next press on it takes it away.
  test('a refused lease says why under the row it was pressed on', () async {
    helper.refuse(
      'set_device_lease',
      code: 'request_failed',
      message: 'No such phone.',
    );
    final controller = await connected();
    const row = '192.168.14.184:5555';

    expect(await controller.setDeviceLease('R5CX61HDS1H', row: row), isFalse);
    expect(controller.adbProblems.keys, [row]);

    helper
      ..stopRefusing('set_device_lease')
      ..reply('set_device_lease', {'result': 'taken'});
    expect(await controller.setDeviceLease('R5CX61HDS1H', row: row), isTrue);
    expect(controller.adbProblems, isEmpty);

    helper.refuse('drop_device_lease', code: 'owner_only', message: 'LITERAL');
    expect(
      await controller.dropDeviceLease(iPhoneUdid, row: 'ios-$iPhoneUdid'),
      isFalse,
    );
    expect(controller.adbProblems.keys, ['ios-$iPhoneUdid']);
  });

  /// A leased phone no list has keeps a row of its lease (see `LeasedOnRow`),
  /// and a refusal of its release stands under it while the lease does — and
  /// goes with it, as a refusal under any row goes with the row, rather than
  /// moving to the top of the block for good.
  test('a refusal under the row of a lease goes with the lease', () async {
    final row = leasedRowKey('R5CX61HDS1H');
    helper.reply('describe_adb', adbSaw());
    final controller = await connected();
    helper.publish(
      snapshotJson()
        ..['device_leases'] = [
          {
            'device': 'R5CX61HDS1H',
            'platform': 'android',
            'holder': {'kind': 'owner'},
            'until': '2026-08-20T04:00:00Z',
            'apps': <Object?>[],
            'waiting': <Object?>[],
          },
        ],
    );
    await pumpEventQueue();
    expect(controller.snapshot!.deviceLeases.keys, ['R5CX61HDS1H']);
    helper.refuse('drop_device_lease', code: 'request_failed', message: 'x');

    expect(await controller.dropDeviceLease('R5CX61HDS1H', row: row), isFalse);
    await controller.refreshAdb();
    expect(controller.adbProblems.keys, [row]);

    helper.publish(snapshotJson());
    await pumpEventQueue();
    await controller.refreshAdb();
    expect(controller.adbProblems, isEmpty);
  });

  /// The block of the device queues (task 547) presses the same leases under a
  /// name of its own: its refusals and its progress are not the devices
  /// block's, and both blocks rest the lease's buttons meanwhile.
  group('a press in the block of the device queues', () {
    const device = 'R5CX61HDS1H';
    final key = deviceQueueKey(device);

    Map<String, Object?> leased() => snapshotJson()
      ..['device_leases'] = [
        {
          'device': device,
          'title': 'Galaxy',
          'platform': 'android',
          'holder': {'kind': 'owner'},
          'until': '2026-08-24T12:00:00Z',
          'apps': <Object?>[],
          'waiting': <Object?>[],
        },
      ];

    test('says its refusal there alone, by the device\'s name, and past the '
        'lease', () async {
      helper.reply('describe_adb', adbSaw());
      final controller = await connected();
      expect(controller.deviceQueuesShown, isFalse);
      helper.publish(leased());
      await pumpEventQueue();
      expect(controller.deviceQueuesShown, isTrue);

      helper.refuse('drop_device_lease', code: 'request_failed', message: 'x');
      expect(await controller.dropDeviceLease(device, row: key), isFalse);
      expect(controller.adbProblems, isEmpty);
      expect(controller.deviceQueueProblems.keys, [device]);
      expect(controller.deviceQueueProblems[device]!.name, 'Galaxy');

      helper.publish(snapshotJson());
      await pumpEventQueue();
      await controller.refreshAdb();
      expect(controller.snapshot!.deviceLeases, isEmpty);
      expect(controller.deviceQueueProblems[device]!.name, 'Galaxy');
      expect(controller.deviceQueuesShown, isTrue);

      controller.dismissAdbProblem(key);
      expect(controller.deviceQueueProblems, isEmpty);
      expect(controller.deviceQueuesShown, isFalse);
    });

    test('it stands while a device that is not there is waited for', () async {
      final controller = await connected();
      helper.publish(
        snapshotJson()
          ..['device_queues'] = [
            {
              'device': device,
              'platform': 'android',
              'off': false,
              'waiting': <Object?>[],
            },
          ],
      );
      await pumpEventQueue();
      expect(controller.deviceQueuesShown, isTrue);
      helper.publish(snapshotJson());
      await pumpEventQueue();
      expect(controller.deviceQueuesShown, isFalse);
    });

    test('rests the lease in both blocks until its snapshot', () async {
      helper
        ..reply('drop_device_lease', {'result': 'dropped', 'device': device})
        ..hold('drop_device_lease');
      final controller = await connected();
      helper.publish(leased());
      await pumpEventQueue();
      expect(controller.leasePressUnderWay(device), isFalse);

      // From a row of the devices block: under way, and not this block's.
      final there = controller.dropDeviceLease(device, row: '10.0.0.2:5555');
      await pumpEventQueue();
      expect(controller.leasePressUnderWay(device), isTrue);
      expect(controller.leasePressUnderWay('another'), isFalse);
      expect(controller.deviceQueuePress(device), isNull);
      helper.letGo('drop_device_lease');
      await there;
      helper.publish(leased());
      await pumpEventQueue();
      expect(controller.leasePressUnderWay(device), isFalse);

      helper.hold('drop_device_lease');
      final here = controller.dropDeviceLease(device, row: key);
      await pumpEventQueue();
      expect(controller.deviceQueuePress(device), AdbPress.releaseLease);
      expect(controller.leasePressUnderWay(device), isTrue);
      helper.letGo('drop_device_lease');
      await here;
      helper.publish(snapshotJson());
      await pumpEventQueue();
      expect(controller.deviceQueuePress(device), isNull);
      expect(controller.leasePressUnderWay(device), isFalse);
    });
  });

  /// Every code the owner's two lease routes can send has a sentence of its
  /// own, as every adb refusal has; the helper's English literal is for its
  /// log.
  test('every lease refusal the helper can send has a sentence here', () async {
    final fixture = jsonDecode(
      File('protocol/fixtures/device-lease-owner-failures.json')
          .readAsStringSync(),
    ) as Map<String, Object?>;
    final codes = (fixture['failures']! as List<Object?>).cast<String>();
    final controller = await connected();
    final said = <String, String>{};

    for (final code in codes) {
      for (final type in [
        'set_device_lease',
        'drop_device_lease',
        'seize_device_lease',
        'hand_over_device_lease',
      ]) {
        helper.refuse(type, code: code, message: 'LITERAL');
      }
      await controller.setDeviceLease('R5CX61HDS1H', row: 'R5CX61HDS1H');
      said[code] = controller.adbProblems['R5CX61HDS1H']!;
      await controller.dropDeviceLease('R5CX61HDS1H', row: 'R5CX61HDS1H');
      expect(controller.adbProblems['R5CX61HDS1H'], said[code], reason: code);
      await controller.seizeDeviceLease('R5CX61HDS1H', row: 'R5CX61HDS1H');
      expect(controller.adbProblems['R5CX61HDS1H'], said[code], reason: code);
      await controller.handOverDeviceLease(
        'R5CX61HDS1H',
        row: 'R5CX61HDS1H',
        to: HandoverTarget.owner,
      );
      expect(controller.adbProblems['R5CX61HDS1H'], said[code], reason: code);
    }

    expect(said.keys, unorderedEquals(codes));
    for (final MapEntry(key: code, value: sentence) in said.entries) {
      expect(sentence, isNot('LITERAL'), reason: code);
    }
    expect(said.values.toSet(), hasLength(codes.length));
    // The phone it does not know, by the name it was asked about.
    expect(said['no_such_device'], contains('R5CX61HDS1H'));
  });

  /// The owner turns a device off from the load block (task 606): the lease he
  /// was asked about goes with the press, and a refusal says which device it is
  /// by the name of the row, whose key no list of devices knows.
  test(
    'a device turned off names the lease the owner was asked about',
    () async {
      helper.reply('shut_down_device', {
        'device': 'S',
        'notice': 'Saqlume: the owner turned S off',
        'notice_vendor': 'claude',
        'notice_session_id': 'thread-1',
      });
      final controller = await connected();
      const row = 'load:device\u0000ios_simulator\u0000S';
      controller.nameLoadRow(row, 'simulator iPhone 17');

      final told = await controller.shutDownDevice(
        'S',
        row: row,
        lease: DeviceLease(
          device: 'S',
          platform: 'ios',
          holder: const OwnerHolder(),
          until: DateTime.utc(2026, 8, 20, 1),
          takenAt: '2026-08-20T00:00:00.123Z',
        ),
      );
      expect(told?.to?.sessionId, 'thread-1');
      expect(helper.requests.last.payload, {
        'device': 'S',
        'lease': '2026-08-20T00:00:00.123Z',
      });
      expect(controller.leasePressUnderWay('S'), isTrue);

      await controller.shutDownDevice('S', row: row, lease: null);
      expect(helper.requests.last.payload, {'device': 'S', 'lease': null});

      helper.refuse(
        'shut_down_device',
        code: 'lease_changed',
        message: 'LITERAL',
      );
      expect(
        await controller.shutDownDevice('S', row: row, lease: null),
        isNull,
      );
      expect(controller.leasePressUnderWay('S'), isFalse);
      expect(controller.adbProblems, isEmpty);
      final problem = controller.loadRowProblems[row]!;
      expect(problem.name, 'simulator iPhone 17');
      expect(problem.said, contains('simulator iPhone 17'));
      controller.dismissAdbProblem(row);
      expect(controller.loadRowProblems, isEmpty);

      // Till it is off no block has a press on its lease, whichever it was
      // turned off from; one that stayed on is free again.
      for (final (shutdowns, busy) in [
        (
          [
            {'device': 'S', 'failed': false},
          ],
          true,
        ),
        (
          [
            {'device': 'S', 'failed': true},
          ],
          false,
        ),
        (const <Object?>[], false),
      ]) {
        helper.publish({...snapshotJson(), 'device_shutdowns': shutdowns});
        await pumpEventQueue();
        expect(controller.leasePressUnderWay('S'), busy);
      }
    },
  );

  test('a routine\'s command stopped after it ended says so', () async {
    helper.reply('stop_routine_run', const {});
    final controller = await connected();
    const row = 'load:routine\u0000/p\u0000r1';
    controller.nameLoadRow(row, 'Nightly');
    await controller.stopRoutineRun(project: '/p', run: 'r1', row: row);
    expect(helper.requests.last.payload, {'project': '/p', 'run': 'r1'});
    expect(controller.loadRowProblems, isEmpty);

    helper.refuse(
      'stop_routine_run',
      code: 'unknown_load_run',
      message: 'LITERAL',
    );
    await controller.stopRoutineRun(project: '/p', run: 'r1', row: row);
    expect(controller.loadRowProblems[row], (
      name: 'Nightly',
      said: 'This command has already ended.',
    ));
  });

  /// A press the helper did and could not write down: the answer is the
  /// outcome with `saved: false`, the press is done, and the row says that
  /// only a restart of the helper would forget it. The seize still hands
  /// back the note to type into the session.
  test('a press not saved is done and says so under the row', () async {
    helper.reply('set_device_lease', {
      'result': 'taken',
      'device': 'R5CX61HDS1H',
      'saved': false,
    });
    helper.reply('seize_device_lease', {
      'result': 'taken',
      'device': 'R5CX61HDS1H',
      'notice': 'Saqlume: the owner took R5CX61HDS1H',
      'notice_vendor': 'codex',
      'notice_session_id': 'thread-1',
      'saved': false,
    });
    final controller = await connected();

    expect(
      await controller.setDeviceLease('R5CX61HDS1H', row: 'R5CX61HDS1H'),
      isTrue,
    );
    final said = controller.adbProblems['R5CX61HDS1H'];
    expect(said, startsWith('Done'));
    expect(said, contains('restarts'));

    final told = await controller.seizeDeviceLease(
      'R5CX61HDS1H',
      row: 'R5CX61HDS1H',
    );
    expect(told?.notice, 'Saqlume: the owner took R5CX61HDS1H');
    expect(told?.to?.sessionId, 'thread-1');
    expect(controller.adbProblems['R5CX61HDS1H'], said);
  });

  /// A session took the phone between the card being drawn and the press:
  /// the helper answers, takes nothing from the session, and says who holds
  /// it. Said under the row, so that the press does not look as if it had
  /// worked.
  test('a phone taken a moment before says who holds it', () async {
    helper.reply('set_device_lease', {
      'result': 'held',
      'device': 'R5CX61HDS1H',
      'holder': {
        'kind': 'session',
        'vendor': 'codex',
        'name': 'TT-2356 team_logger',
        'live': true,
      },
    });
    final controller = await connected();

    expect(
      await controller.setDeviceLease('R5CX61HDS1H', row: 'R5CX61HDS1H'),
      isTrue,
    );
    expect(
      controller.adbProblems['R5CX61HDS1H'],
      'Already held: TT-2356 team_logger. Release it first to take it',
    );

    helper.reply('set_device_lease', {'result': 'held'});
    await controller.setDeviceLease('R5CX61HDS1H', row: 'R5CX61HDS1H');
    expect(
      controller.adbProblems['R5CX61HDS1H'],
      'Already held by an agent session. Release it first to take it',
    );
  });

  /// By the owner's word of 2026-09-26: a phone Flutter would refuse over
  /// Developer Mode is prepared the way Xcode prepares one before a build, and
  /// the list is asked again at once so the row says what Xcode says now.
  test('preparing an iPhone asks the helper and then the iOS list', () async {
    final unconfirmed = {
      'udid': iPhoneUdid,
      'link': 'network',
      'name': 'iPhone (nashol)',
      'xcode': {
        'developer_mode': 'unknown',
        'paired': true,
        'reach': 'network',
      },
    };
    helper.reply('describe_ios', iosSaw(devices: [unconfirmed]));
    final controller = await connected();
    await controller.refreshIos();
    expect(
      controller.ios.devices.single.xcode?.readiness,
      XcodeReadiness.developerMode,
    );
    helper.reply(
      'describe_ios',
      iosSaw(
        devices: [
          {
            ...unconfirmed,
            'xcode': {
              'developer_mode': 'enabled',
              'paired': true,
              'reach': 'network',
            },
          },
        ],
      ),
    );

    expect(await controller.prepareIosDevice(iPhoneUdid), isTrue);

    final sent = helper.requests.map((request) => request.type).toList();
    expect(sent.sublist(sent.lastIndexOf('prepare_ios_device')), [
      'prepare_ios_device',
      'describe_ios',
    ]);
    expect(
      helper.requests
          .lastWhere((request) => request.type == 'prepare_ios_device')
          .payload,
      {'udid': iPhoneUdid},
    );
    expect(
      controller.ios.devices.single.xcode?.readiness,
      XcodeReadiness.ready,
    );
  });

  /// By the owner's word of 2026-10-05: a phone Flutter would refuse as
  /// unpaired is paired from its row, and the list is asked again at once.
  test('pairing an iPhone asks the helper and then the iOS list', () async {
    final unpaired = {
      'udid': iPhoneUdid,
      'link': 'usb',
      'name': 'iPhone (nashol)',
      'xcode': {'developer_mode': 'unknown', 'paired': false, 'reach': 'usb'},
    };
    helper.reply('describe_ios', iosSaw(devices: [unpaired]));
    final controller = await connected();
    await controller.refreshIos();
    expect(
      controller.ios.devices.single.xcode?.readiness,
      XcodeReadiness.unpaired,
    );
    helper.reply(
      'describe_ios',
      iosSaw(
        devices: [
          {
            ...unpaired,
            'xcode': {
              'developer_mode': 'enabled',
              'paired': true,
              'reach': 'usb',
            },
          },
        ],
      ),
    );

    expect(await controller.pairIosDevice(iPhoneUdid), isTrue);

    final sent = helper.requests.map((request) => request.type).toList();
    expect(sent.sublist(sent.lastIndexOf('pair_ios_device')), [
      'pair_ios_device',
      'describe_ios',
    ]);
    expect(
      helper.requests
          .lastWhere((request) => request.type == 'pair_ios_device')
          .payload,
      {'udid': iPhoneUdid},
    );
    expect(
      controller.ios.devices.single.xcode?.readiness,
      XcodeReadiness.ready,
    );
  });

  /// What to do about a pairing that did not go through is the phone's
  /// business — unlock it, answer it — so it has sentences of its own.
  for (final (code, said) in [
    (
      'xcode_pair_refused',
      'Xcode could not pair the phone. Unlock it and try again; the system '
          'log says what Xcode said',
    ),
    (
      'xcode_pair_timed_out',
      'Xcode did not pair the phone in 60 seconds. Unlock it and answer if it '
          'asks whether to trust this Mac',
    ),
  ]) {
    test('a pairing that failed with $code is said under the phone', () async {
      helper.reply(
        'describe_ios',
        iosSaw(
          devices: [
            {'udid': iPhoneUdid, 'link': 'usb', 'name': 'iPhone (nashol)'},
          ],
        ),
      );
      helper.refuse('pair_ios_device', code: code, message: 'For the log.');
      final controller = await connected();
      await controller.refreshIos();

      expect(await controller.pairIosDevice(iPhoneUdid), isFalse);

      expect(controller.adbProblems, {iosRowKey(iPhoneUdid): said});
    });
  }

  /// Xcode's own words stay in the system log; the panel says the code in the
  /// owner's language, under the row.
  test('a refusal to prepare is said under the phone', () async {
    helper.reply(
      'describe_ios',
      iosSaw(
        devices: [
          {'udid': iPhoneUdid, 'link': 'network', 'name': 'iPhone (nashol)'},
        ],
      ),
    );
    helper.refuse(
      'prepare_ios_device',
      code: 'xcode_refused',
      message: 'Xcode could not do it. The system log says what it said.',
    );
    final controller = await connected();
    await controller.refreshIos();

    expect(await controller.prepareIosDevice(iPhoneUdid), isFalse);

    expect(controller.adbProblems, {
      iosRowKey(iPhoneUdid):
          'Xcode could not prepare the phone. The system log says what it said',
    });
  });

  /// The refusal lives by the rule the adb ones do: as long as the row it was
  /// pressed on stands as the same kind of row. An iPhone that attaches has no
  /// bin left for the sentence to be about.
  test('a refusal to forget an iPhone goes once it attaches', () async {
    helper.reply(
      'describe_ios',
      iosSaw(
        remembered: [
          {'udid': iPhoneUdid, 'name': 'iPhone (nashol)'},
        ],
      ),
    );
    helper.refuse(
      'forget_ios_device',
      code: 'internal_error',
      message: 'The database is not available.',
    );
    final controller = await connected();
    await controller.refreshIos();
    await controller.forgetIosDevice(iPhoneUdid);
    expect(controller.adbProblems.keys, [
      iosRowKey(iPhoneUdid),
    ], reason: 'the phone is still remembered, and the sentence under it');

    helper.reply(
      'describe_ios',
      iosSaw(
        devices: [
          {'udid': iPhoneUdid, 'link': 'network', 'name': 'iPhone (nashol)'},
        ],
      ),
    );
    await controller.refreshIos();

    expect(controller.adbProblems, isEmpty);
  });

  /// The server's sentence stands at the top of the block and under no row, so
  /// no row leaving takes it away: the next press does, or the cross.
  test('a refusal about the server stays whatever the phones do', () async {
    helper.refuse(
      'start_adb_server',
      code: 'adb_binary_not_found',
      message: 'adb was not found.',
    );
    final controller = await connected();
    await controller.startAdbServer();

    helper.reply('describe_adb', adbSaw(devices: [onCable('RZCXC0LYZ8Y')]));
    await controller.refreshAdb();

    expect(controller.adbProblems.keys, ['server']);
  });

  /// By the owner's word of 2026-09-24 — «если я одновременно буду искать два
  /// телефона, то ошибка последнего затирает ошибку первого». One sentence for
  /// the whole block was wiped by the second press as it started, and the
  /// second answer took its place.
  test('two phones looked for at once keep a refusal each', () async {
    helper.refuse(
      'connect_device_at_address',
      code: 'adb_phone_unreachable',
      message: 'Nothing on the network answers at that address.',
    );
    helper.hold('connect_device_at_address');
    final controller = await connected();

    final first = controller.connectDeviceAtAddress('192.168.15.157:5555');
    final second = controller.connectDeviceAtAddress('192.168.14.184:5555');
    await Future<void>.delayed(Duration.zero);
    helper.letGo('connect_device_at_address');
    await Future.wait([first, second]);

    expect(controller.adbProblems.keys, {
      '192.168.15.157:5555',
      '192.168.14.184:5555',
    });
  });

  test('a press on one phone leaves the refusal of another', () async {
    helper.refuse(
      'connect_device_at_address',
      code: 'adb_phone_unreachable',
      message: 'Nothing on the network answers at that address.',
    );
    final controller = await connected();
    await controller.connectDeviceAtAddress('192.168.15.157:5555');
    helper.hold('connect_device_at_address');

    final second = controller.connectDeviceAtAddress('192.168.14.184:5555');
    await Future<void>.delayed(Duration.zero);

    expect(controller.adbProblems.keys, [
      '192.168.15.157:5555',
    ], reason: 'the second press is still on its way');
    helper.letGo('connect_device_at_address');
    await second;
  });

  /// By the owner's word of 2026-09-24: read, then taken away. Until then the
  /// sentence stood until the next press, and a press is the one thing a
  /// sentence saying the phone is away asks him not to make.
  test('a refusal read can be taken away without a press', () async {
    helper.refuse(
      'connect_device_at_address',
      code: 'adb_phone_unreachable',
      message: 'Nothing on the network answers at that address.',
    );
    final controller = await connected();
    await controller.connectDeviceAtAddress('192.168.15.157:5555');
    await controller.connectDeviceAtAddress('192.168.14.184:5555');
    final asked = helper.requests.length;

    controller.dismissAdbProblem('192.168.15.157:5555');

    expect(controller.adbProblems.keys, [
      '192.168.14.184:5555',
    ], reason: 'the cross takes away its own sentence and no other');
    expect(helper.requests.length, asked, reason: 'nothing is sent to adb');
  });

  test('adb is not asked while the panel is shut', () async {
    final controller = await connected();

    // The whole reason the route is asked rather than streamed: a shut panel
    // must not touch a foreign daemon. Nothing here opened one.
    expect(
      helper.requests.where((request) => request.type == 'describe_adb'),
      isEmpty,
    );
    expect(controller.adb.isEmpty, isTrue);
    expect(controller.knowsAdb, isTrue);
  });

  test('an older helper that does not know adb is not a failure', () async {
    helper.refuse(
      'describe_adb',
      code: 'unknown_request',
      message: 'Unknown saqlume request type',
    );
    final controller = await connected();

    await controller.refreshAdb();

    expect(controller.knowsAdb, isFalse);
    expect(controller.operationError, isNull);
  });

  test('a press holds its own row until the answer comes back', () async {
    helper.reply('describe_adb', {
      'server': {'live': true, 'version': 41},
      'devices': [
        {
          'serial': 'RZCX61HDS1H',
          'state': 'device',
          'link': 'usb',
          'model': 'SM_A556E',
        },
      ],
      'remembered': <Object?>[],
    });
    helper.reply('connect_device_over_wifi', {
      'serial': 'RZCX61HDS1H',
      'address': '192.168.14.184:5555',
    });
    final controller = await connected();
    await controller.refreshAdb();
    helper.hold('connect_device_over_wifi');

    final press = controller.connectDeviceOverWifi('RZCX61HDS1H');
    await pumpEventQueue();
    // Which press, not only that one is under way: the block says it in words.
    expect(controller.adbUnderWay('RZCX61HDS1H'), AdbPress.toWifi);

    helper.letGo('connect_device_over_wifi');
    expect(await press, isTrue);
    expect(controller.adbUnderWay('RZCX61HDS1H'), isNull);
    // The row he pressed is drawn from what the server sees, so it is asked
    // again by the press itself.
    expect(
      helper.requests.where((request) => request.type == 'describe_adb').length,
      2,
    );
  });

  test('a controller disposed mid-request stops talking to its listeners', () async {
    // Built here rather than through the helper above: this case disposes the
    // controller itself, and a teardown that disposed it again would be the
    // failure instead of the one being asked about.
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    await controller.start();

    // Closing the window does not unwind the questions already asked, and their
    // answers used to arrive at a notifier that no longer existed.
    final inFlight = controller.refreshHistory();
    controller.dispose();

    await expectLater(inFlight, completes);
  });

  /// The dashboard asks for a day and the compact panel for an hour, of the same
  /// route. Said here rather than in the panel, because what is under test is the
  /// controller honouring the window it was given instead of the day it used to
  /// hard-code.
  test('the chart asks for the span the controller was given', () async {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      chartSpan: const Duration(hours: 1),
    );
    addTearDown(controller.dispose);
    await controller.start();
    await pumpEventQueue();
    helper.publish(snapshotJson());
    await pumpEventQueue();

    final asked = helper.requests.lastWhere(
      (request) => request.type == 'query_host_series',
    );
    final from = DateTime.parse(asked.payload['from']! as String);
    final to = DateTime.parse(asked.payload['to']! as String);
    expect(to.difference(from), const Duration(hours: 1));
    // One bucket a minute rather than the cap: 720 over an hour would be one
    // every five seconds, finer than the helper samples.
    expect(asked.payload['buckets'], 60);
  });

  test('reads both registration states as it starts', () async {
    final controller = await connected();

    expect(controller.helperRegistration, NativeServiceStatus.enabled);
    expect(controller.loginItemRegistration, NativeServiceStatus.notRegistered);
    expect(
      host.calls.map((call) => call.method),
      containsAll(['helperStatus', 'mainAppLoginStatus']),
    );
  });

  test(
    'a session that leaves the snapshot takes its waiting runs with it',
    () async {
      final root = Directory.systemTemp.createTempSync('saqlume-controller-');
      addTearDown(() => root.deleteSync(recursive: true));
      final runs = RunBook(
        journal: await RunJournal.open(Directory('${root.path}/runs')),
        consent: Consent(() => AgentRunPolicy.ask),
        spawn: (_, _, {required workingDirectory, required environment}) =>
            throw const ProcessException('nothing', []),
        environment: SynchronousFuture(const {}),
      );
      // Its journal writes with `chmod`; see run_book_test.dart.
      addTearDown(() async {
        await runs.settled;
        runs.dispose();
      });
      final controller = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => DateTime.parse(fixedCapturedAt),
        runs: runs,
      );
      addTearDown(controller.dispose);
      await controller.start();
      await pumpEventQueue();
      RunAsk asking(String session) => RunAsk(
        sessionId: session,
        sessionName: null,
        sessionCwd: null,
        argv: const ['true'],
        cwd: root.path,
        reason: 'a check',
      );
      final staying = await runs.ask(asking('session-1'));
      final leaving = await runs.ask(asking('session-2'));

      // The ids the helper sends as `session.id` are the snapshot's
      // `AgentSession.id`.
      helper.publish(snapshotJson(agents: [agentSessionJson(id: 'session-1')]));
      await pumpEventQueue();

      expect(controller.runs, same(runs));
      expect(runs.describe(staying.runId)!.status, RunStatus.awaitingOwner);
      expect(runs.describe(leaving.runId)!.status, RunStatus.withdrawn);
    },
  );

  test('a session past the end of a full list is not taken for gone', () async {
    final root = Directory.systemTemp.createTempSync('saqlume-controller-');
    addTearDown(() => root.deleteSync(recursive: true));
    final runs = RunBook(
      journal: await RunJournal.open(Directory('${root.path}/runs')),
      consent: Consent(() => AgentRunPolicy.ask),
      spawn: (_, _, {required workingDirectory, required environment}) =>
          throw const ProcessException('nothing', []),
      environment: SynchronousFuture(const {}),
    );
    // Its journal writes with `chmod`; see run_book_test.dart.
    addTearDown(() async {
      await runs.settled;
      runs.dispose();
    });
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      runs: runs,
    );
    addTearDown(controller.dispose);
    await controller.start();
    await pumpEventQueue();
    final waiting = await runs.ask(
      RunAsk(
        sessionId: 'session-past-the-end',
        sessionName: null,
        sessionCwd: null,
        argv: const ['true'],
        cwd: root.path,
        reason: 'a check',
      ),
    );

    helper.publish(
      snapshotJson(
        agents: [
          for (var i = 0; i < Snapshot.agentLimit; i += 1)
            agentSessionJson(id: 'session-$i'),
        ],
      ),
    );
    await pumpEventQueue();

    expect(controller.snapshot!.agents, hasLength(Snapshot.agentLimit));
    expect(runs.describe(waiting.runId)!.status, RunStatus.awaitingOwner);
  });

  group('runs waiting for the owner', () {
    late Directory root;
    late RunBook runs;
    late CaptureBook captures;
    late AppController controller;
    late List<String> spawned;

    setUp(() async {
      root = Directory.systemTemp.createTempSync('saqlume-controller-');
      addTearDown(() => root.deleteSync(recursive: true));
      spawned = [];
      runs = RunBook(
        journal: await RunJournal.open(Directory('${root.path}/runs')),
        consent: Consent(() => controller.settings.agentRunPolicy),
        spawn:
            (executable, _, {required workingDirectory, required environment}) {
              spawned.add(executable);
              throw ProcessException(executable, const []);
            },
        environment: SynchronousFuture(const {}),
      );
      // Its journal writes with `chmod`; see run_book_test.dart.
      addTearDown(() async {
        await runs.settled;
        runs.dispose();
      });
      captures = CaptureBook();
      addTearDown(captures.dispose);
      controller = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => DateTime.parse(fixedCapturedAt),
        runs: runs,
        captures: captures,
      );
      addTearDown(controller.dispose);
      await controller.start();
      await pumpEventQueue();
    });

    Future<RunRecord> ask(String session) => runs.ask(
      RunAsk(
        sessionId: session,
        sessionName: null,
        sessionCwd: null,
        argv: const ['true'],
        cwd: root.path,
        reason: 'a check',
      ),
    );

    /// Waits until every run of [ids] has ended, by the book's own word.
    ///
    /// An allowed run takes real file reads and writes before its record turns
    /// final, and how many turns of the event loop they take depends on the
    /// load of the machine. A fixed `pumpEventQueue` looked at the record
    /// meanwhile, still `awaitingOwner`. Bounded, so a run that never ends
    /// fails the test at once rather than at the runner's timeout.
    Future<void> untilEnded(Iterable<String> ids) async {
      bool ended() => ids.every((id) => runs.describe(id)!.status.isFinal);
      if (ended()) return;
      final done = Completer<void>();
      void check() {
        if (ended() && !done.isCompleted) done.complete();
      }

      runs.addListener(check);
      try {
        await done.future.timeout(const Duration(seconds: 10));
      } finally {
        runs.removeListener(check);
      }
    }

    List<Map<String, Object?>> live() => [
      agentSessionJson(id: 'session-1'),
      agentSessionJson(id: 'session-2'),
    ];

    /// The setting may change on the settings page as well as on the plaque,
    /// and the snapshot is where the window first hears of it either way.
    for (final (policy, ended) in [
      ('allow', RunStatus.spawnFailed),
      ('deny', RunStatus.denied),
    ]) {
      test('a snapshot that says $policy settles everything waiting', () async {
        helper.publish(snapshotJson(agents: live()));
        await pumpEventQueue();
        final first = await ask('session-1');
        final second = await ask('session-2');

        helper.publish(
          snapshotJson(
            agents: live(),
            settings: settingsJson(agentRunPolicy: policy),
          ),
        );
        await pumpEventQueue();
        await untilEnded([first.runId, second.runId]);

        expect(runs.pending, isEmpty);
        expect(runs.describe(first.runId)!.status, ended);
        expect(runs.describe(second.runId)!.status, ended);
        expect(spawned, policy == 'allow' ? ['true', 'true'] : isEmpty);
      });
    }

    test('a snapshot under ask leaves them waiting', () async {
      helper.publish(snapshotJson(agents: live()));
      await pumpEventQueue();
      await ask('session-1');

      helper.publish(snapshotJson(agents: live()));
      await pumpEventQueue();

      expect(runs.pending, hasLength(1));
    });

    test('the setting in the snapshot decides the pictures waiting', () async {
      final picture = captures.ask(
        const CaptureOutsider(),
        const ScreenSubject(),
      );

      helper.publish(
        snapshotJson(
          agents: live(),
          settings: settingsJson(agentCapturePolicy: 'allow'),
        ),
      );
      await pumpEventQueue();

      expect(await picture, CaptureAnswer.allowed);
    });
  });

  test('keeps the last snapshot when the helper goes away', () async {
    final controller = await connected(
      now: DateTime.parse('2026-08-24T09:00:30.000Z'),
    );
    helper.publish(snapshotJson(agents: [agentSessionJson()]));
    await pumpEventQueue();

    expect(controller.snapshot?.agents.single.vendor, AgentVendor.codex);
    expect(controller.isStale, isFalse);

    await helper.breakConnection();
    await pumpEventQueue();

    expect(controller.connectionState, HelperConnectionState.reconnecting);
    expect(controller.snapshot, isNotNull, reason: 'stale data still informs');
    expect(controller.snapshotAge, const Duration(seconds: 30));
  });

  /// A request that waited its turn behind slower ones on a loaded Mac is
  /// given up on at half a minute, and the client is back a quarter of a
  /// second later. Called stale at once, the notice over the console and the
  /// faded panel blinked for that moment (the owner, 2026-10-27).
  test(
    'a helper back within the grace never shows its data as stale',
    () async {
      var now = DateTime.parse(fixedCapturedAt);
      void Function()? beat;
      final controller = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => now,
        ticker: (period, tick) {
          beat = tick;
          return () => beat = null;
        },
      );
      addTearDown(controller.dispose);
      await controller.start();
      await pumpEventQueue();
      helper.publish(snapshotJson());
      await pumpEventQueue();

      await helper.breakConnection();
      await pumpEventQueue();
      expect(controller.isStale, isFalse);
      now = now.add(const Duration(seconds: 4));
      beat!();
      expect(controller.isStale, isFalse);

      helper.acceptsConnections = true;
      helper.allowReconnect();
      await pumpEventQueue();

      expect(controller.connectionState, HelperConnectionState.connected);
      expect(controller.isStale, isFalse);
      expect(
        beat,
        isNull,
        reason: 'a helper that answers needs no clock of ours',
      );
    },
  );

  test('a helper away past the grace shows its data as stale', () async {
    var now = DateTime.parse(fixedCapturedAt);
    void Function()? beat;
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => now,
      ticker: (period, tick) {
        beat = tick;
        return () => beat = null;
      },
    );
    addTearDown(controller.dispose);
    await controller.start();
    await pumpEventQueue();
    helper.publish(snapshotJson());
    await pumpEventQueue();
    await helper.breakConnection();
    await pumpEventQueue();
    var told = 0;
    controller.addListener(() => told += 1);

    now = now.add(AppController.defaultStaleGrace);
    beat!();

    expect(controller.isStale, isTrue);
    expect(told, 1, reason: 'the notice is drawn when the grace runs out');
  });

  /// Two switches flicked inside one round trip: each travels alone, so the
  /// second cannot undo the first, nor what somebody else changed meanwhile
  /// (task 559).
  test(
    'a second switch flicked before the first is answered keeps both',
    () async {
      final controller = await connected();
      helper.publish(snapshotJson());
      await pumpEventQueue();
      helper.hold('change_setting');

      final first = controller.changeSetting(HelperSetting.telegram, true);
      final second = controller.changeSetting(HelperSetting.updateChecks, true);
      helper.letGo('change_setting');
      await first;
      await second;

      expect(
        [
          for (final request in helper.requests)
            if (request.type == 'change_setting') request.payload,
        ],
        [
          {'key': 'telegram.on', 'value': true},
          {'key': 'updates.check', 'value': true},
        ],
      );
      expect(controller.settings.telegramEnabled, isTrue);
      expect(controller.settings.updateChecksEnabled, isTrue);
    },
  );

  /// The owner's word of 2026-10-30: «сразу делать то, что ожидаем. и только
  /// потом подтверждать (или отвергать)». A switch used to jump back until the
  /// helper's next snapshot carried it.
  test(
    'a switch stands as flicked at once, until the helper says it',
    () async {
      final controller = await connected();
      helper.publish(snapshotJson());
      await pumpEventQueue();
      expect(controller.settings.telegramEnabled, isFalse);
      var told = 0;
      controller.addListener(() => told++);
      helper.hold('change_setting');

      final write = controller.changeSetting(HelperSetting.telegram, true);

      // Not answered yet: the screen already shows it.
      expect(controller.settings.telegramEnabled, isTrue);
      expect(told, greaterThan(0), reason: 'the screen is told at once');

      // A snapshot the helper made before the write says the old word.
      helper.publish(snapshotJson());
      await pumpEventQueue();
      expect(controller.settings.telegramEnabled, isTrue);

      helper.letGo('change_setting');
      expect(await write, isTrue);
      expect(controller.settings.telegramEnabled, isTrue);

      helper.publish(
        snapshotJson(settings: settingsJson(telegramEnabled: true)),
      );
      await pumpEventQueue();
      expect(controller.settings.telegramEnabled, isTrue);
    },
  );

  test('another setting changed meanwhile shows under a press', () async {
    final controller = await connected();
    helper.publish(snapshotJson());
    await pumpEventQueue();
    helper.hold('change_setting');
    unawaited(controller.changeSetting(HelperSetting.telegram, true));

    // A hand in the file, or a session.
    helper.publish(snapshotJson(settings: settingsJson(theme: 'dark')));
    await pumpEventQueue();

    expect(controller.settings.theme, AppTheme.dark);
    expect(controller.settings.telegramEnabled, isTrue);
    helper.letGo('change_setting');
  });

  /// Dark and back: the snapshot from before both says what the second press
  /// asks for, and is not its answer.
  test('an old snapshot between two presses of one setting', () async {
    final controller = await connected();
    helper.publish(snapshotJson());
    await pumpEventQueue();
    helper.hold('change_setting');
    unawaited(controller.changeSetting(HelperSetting.theme, AppTheme.dark));
    unawaited(controller.changeSetting(HelperSetting.theme, AppTheme.system));
    helper.publish(snapshotJson());
    await pumpEventQueue();

    // The helper has written the first and not yet the second.
    helper.publish(snapshotJson(settings: settingsJson(theme: 'dark')));
    await pumpEventQueue();

    expect(controller.settings.theme, AppTheme.system);
    helper.letGo('change_setting');
  });

  test('a setting not written says why', () async {
    final controller = await connected();
    helper.publish(snapshotJson());
    await pumpEventQueue();
    for (final (code, said) in [
      (
        'setting_not_written',
        'The setting is as it was: the settings file could not be written.',
      ),
      (
        'setting_file_busy',
        'The setting is as it was: another program is writing the settings '
            'file. Try again.',
      ),
    ]) {
      helper.refuse('change_setting', code: code, message: 'LITERAL');
      expect(
        await controller.changeSetting(HelperSetting.theme, AppTheme.dark),
        isFalse,
      );
      expect(controller.operationError, said, reason: code);
      expect(controller.settings.theme, AppTheme.system);
    }
  });

  test('a switch the helper refuses goes back to its word', () async {
    final controller = await connected();
    helper.publish(snapshotJson());
    await pumpEventQueue();
    helper.refuse(
      'change_setting',
      code: 'telegram_unavailable',
      message: 'Telegram did not accept the token.',
    );

    final write = controller.changeSetting(HelperSetting.telegram, true);
    expect(controller.settings.telegramEnabled, isTrue);

    expect(await write, isFalse);
    expect(controller.settings.telegramEnabled, isFalse);
    expect(controller.operationError, 'Telegram did not accept the token.');
  });

  test('keeps the snapshot when an operation is refused', () async {
    final controller = await connected();
    helper.publish(snapshotJson());
    await pumpEventQueue();
    helper.refuse(
      'change_setting',
      code: 'telegram_unavailable',
      message: 'Telegram did not accept the token.',
    );

    await controller.changeSetting(HelperSetting.telegram, true);

    expect(controller.operationError, 'Telegram did not accept the token.');
    expect(controller.snapshot, isNotNull);
  });

  /// The banner answers what the owner clicked. A refresh he never asked for is
  /// welcome to fail quietly, but it may not carry away the sentence that says
  /// why his own click did nothing.
  test(
    "a refusal he asked for outlives a background refresh that worked",
    () async {
      final controller = await connected();
      helper.publish(snapshotJson());
      await pumpEventQueue();
      helper.refuse(
        'change_setting',
        code: 'telegram_unavailable',
        message: 'Telegram did not accept the token.',
      );

      await controller.changeSetting(HelperSetting.sleepMode, SleepMode.always);
      expect(controller.operationError, 'Telegram did not accept the token.');

      await controller.refreshHistory();

      expect(controller.operationError, 'Telegram did not accept the token.');
    },
  );

  /// «Helper не ответил, окно подключается к нему заново» says what the window
  /// is going through. Said for a refresh the owner never asked for, it stood
  /// on 2026-11-18 long after the helper answered again, saying a reconnection
  /// that was over. The reconnection takes it back.
  test(
    'a lost helper said for a refresh goes when the helper is back',
    () async {
      final controller = await connected();
      helper.publish(snapshotJson());
      await pumpEventQueue();
      await helper.breakConnection();
      await pumpEventQueue();

      await controller.refreshHistory();
      expect(controller.operationError, isNotNull);

      helper.acceptsConnections = true;
      helper.allowReconnect();
      await pumpEventQueue();

      expect(controller.isConnected, isTrue);
      expect(controller.operationError, isNull);
    },
  );

  /// The same words said for the owner's own click are the answer to it: what
  /// he pressed did not happen. The helper coming back does not do it for him,
  /// so the notice stays, saying the helper is back and the press is still to
  /// be repeated — in the colour of success, by his word of 2026-11-18.
  test('a lost helper said for his click says it is back when it is', () async {
    final controller = await connected();
    helper.publish(snapshotJson(settings: settingsJson(language: 'ru')));
    await pumpEventQueue();
    await helper.breakConnection();
    await pumpEventQueue();

    await controller.changeSetting(HelperSetting.sleepMode, SleepMode.always);
    expect(controller.operationError, startsWith('Helper не ответил'));
    expect(controller.operationErrorHelperBack, isFalse);

    helper.acceptsConnections = true;
    helper.allowReconnect();
    await pumpEventQueue();

    expect(controller.isConnected, isTrue);
    expect(controller.operationError, startsWith('Helper снова отвечает'));
    expect(controller.operationErrorHelperBack, isTrue);

    controller.dismissError();
    expect(controller.operationError, isNull);
    expect(controller.operationErrorHelperBack, isFalse);
  });

  /// Whether a command worked is the command's own answer. Read off the shared
  /// error instead, it says whatever happened last anywhere in the window.
  test(
    'saving the token answers for itself, not for what failed elsewhere',
    () async {
      final controller = await connected();
      helper.publish(snapshotJson());
      await pumpEventQueue();
      helper.reply('set_telegram_token', const {});
      helper.refuse(
        'query_history',
        code: 'request_failed',
        message: 'The helper request could not be completed',
      );
      await controller.refreshHistory();

      expect(await controller.setTelegramToken('123:abc'), isTrue);
    },
  );

  /// Linux keeps the token in KWallet (task 109): a locked or missing store
  /// is said in the owner's words, not as a request that failed.
  test('a token the secret store cannot take says why', () async {
    final controller = await connected();
    helper.publish(snapshotJson(settings: settingsJson(language: 'ru')));
    await pumpEventQueue();

    for (final (code, said) in [
      (
        'secret_store_locked',
        'Хранилище секретов заперто: открой KWallet, и saqlume им воспользуется.',
      ),
      (
        'secret_store_unavailable',
        'Токен Telegram негде хранить: нет Secret Service, или в KWallet ещё '
            'нет кошелька.',
      ),
    ]) {
      helper.refuse('set_telegram_token', code: code, message: 'LITERAL');
      expect(await controller.setTelegramToken('123:abc'), isFalse);
      expect(controller.operationError, said, reason: code);
    }
  });

  /// The helper answers with a code beside its sentence, and the code is what
  /// this side can say in the owner's language.
  test('a failure this build knows is said in the owner\'s language', () async {
    final controller = await connected();
    helper.publish(snapshotJson(settings: settingsJson(language: 'ru')));
    await pumpEventQueue();
    helper.refuse(
      'change_setting',
      code: 'request_failed',
      message: 'The helper request could not be completed',
    );

    await controller.changeSetting(HelperSetting.sleepMode, SleepMode.always);

    expect(controller.operationError, 'Helper не смог выполнить запрос.');
  });

  /// A code this build has never heard of falls back to the helper's own prose.
  /// English, and not ideal — but the alternative is a failure the owner cannot
  /// read at all, and covering every one needs work on the helper side.
  test(
    'a failure this build cannot name keeps the helper\'s own words',
    () async {
      final controller = await connected();
      helper.publish(snapshotJson(settings: settingsJson(language: 'ru')));
      await pumpEventQueue();
      helper.refuse(
        'change_setting',
        code: 'something_a_later_helper_knows',
        message: 'Something specific the helper wanted to say.',
      );

      await controller.changeSetting(HelperSetting.sleepMode, SleepMode.always);

      expect(
        controller.operationError,
        'Something specific the helper wanted to say.',
      );
    },
  );

  /// The one failure this side raises itself rather than reading off a code the
  /// helper sent. It used to reach the owner in the English of its own
  /// `toString`, beside a panel speaking his language.
  test(
    'a registration that did not bring the helper up speaks his language',
    () async {
      // Built here rather than through the helper above: this case needs the
      // deadline short enough to reach, and a helper that goes away and stays
      // away — which is the whole situation being asked about.
      final controller = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => DateTime.parse(fixedCapturedAt),
        helperStartDeadline: Duration.zero,
      );
      addTearDown(controller.dispose);
      await controller.start();
      helper.publish(snapshotJson(settings: settingsJson(language: 'ru')));
      await pumpEventQueue();
      host
        ..reply('unregisterHelper', 'not_registered')
        ..reply('registerHelper', 'enabled');
      await helper.breakConnection();
      await pumpEventQueue();

      await controller.registerHelper();

      expect(
        controller.operationError,
        startsWith('saqlume записал регистрацию helper'),
      );
    },
  );

  test('asks for a history window one answer can actually hold', () async {
    final controller = await connected(
      now: DateTime.parse('2026-08-24T09:00:00.000Z'),
    );
    helper.reply(
      'query_history',
      historyPageJson(hostSamples: [hostSampleJson()]),
    );

    await controller.refreshHistory();

    final request = helper.requests.lastWhere(
      (request) => request.type == 'query_history',
    );
    // The helper answers with the oldest rows of the window and takes no
    // cursor, so a wider window would return an older past, not a longer one.
    expect(request.payload['from'], '2026-08-24T08:00:00.000Z');
    expect(request.payload['to'], '2026-08-24T09:00:00.000Z');
    expect(request.payload['limit'], 2000);
    expect(controller.history.hostSamples, hasLength(1));
  });

  test('asks for a day of host history thinned into buckets', () async {
    final controller = await connected(
      now: DateTime.parse('2026-08-24T09:00:00.000Z'),
    );
    helper.reply(
      'query_host_series',
      hostSeriesJson(buckets: [hostSeriesBucketJson()]),
    );

    await controller.refreshHostSeries();

    final request = helper.requests.lastWhere(
      (request) => request.type == 'query_host_series',
    );
    expect(request.payload['from'], '2026-08-23T09:00:00.000Z');
    expect(request.payload['to'], '2026-08-24T09:00:00.000Z');
    expect(request.payload['buckets'], 720);
    expect(controller.processorSeries.buckets, hasLength(1));
    expect(controller.processorSeries.bucketSeconds, 300);
  });

  test('the side panels get an hour of their own beside the day', () async {
    await connected(now: DateTime.parse('2026-08-24T09:00:00.000Z'));

    final asked = [
      for (final request in helper.requests)
        if (request.type == 'query_host_series') request.payload,
    ];
    // The hour first: the cases above read the day as the last one asked.
    expect(asked, hasLength(2));
    expect(asked.first['from'], '2026-08-24T08:00:00.000Z');
    expect(asked.first['buckets'], 60);
    expect(asked.last['from'], '2026-08-23T09:00:00.000Z');
    expect(asked.last['buckets'], 720);
  });

  test('panel.charts_span: the panel asks for as much at once', () async {
    final values = ValueNotifier(const WindowValues());
    addTearDown(values.dispose);
    final controller = await connected(
      now: DateTime.parse('2026-08-24T09:00:00.000Z'),
      values: values,
    );
    List<Object?> asked() => [
      for (final request in helper.requests)
        if (request.type == 'query_host_series') request.payload['from'],
    ];
    final before = asked().length;
    values.value = WindowValues.fromJson({'panel.charts_span': 6})!;
    await pumpEventQueue();
    expect(asked().skip(before), ['2026-08-24T03:00:00.000Z']);
    expect(controller.glanceSpan, const Duration(hours: 6));

    final after = asked().length;
    values.value = WindowValues.fromJson({
      'panel.charts_span': 6,
      'limits.every': 9,
    })!;
    await pumpEventQueue();
    expect(asked(), hasLength(after), reason: 'another number');
  });

  /// Task 565: the window holds a day and more of what it heard, and a week
  /// would get a hole where that begins.
  test('charts longer than a day are asked for again once an hour', () async {
    var now = DateTime.parse('2026-08-24T09:00:00.000Z');
    final values = ValueNotifier(
      WindowValues.fromJson({'panel.charts_span': 168})!,
    );
    addTearDown(values.dispose);
    final notes = <String>[];
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => now,
      values: values,
      note: notes.add,
    );
    addTearDown(controller.dispose);
    helper.reply(
      'query_host_series',
      hostSeriesJson(buckets: [hostSeriesBucketJson()]),
    );
    await controller.start();
    await pumpEventQueue();
    Future<int> askedAfter(Duration passed) async {
      now = now.add(passed);
      helper.publish(snapshotJson(capturedAt: now.toIso8601String()));
      await pumpEventQueue();
      return helper.requests
          .where((request) => request.type == 'query_host_series')
          .length;
    }

    final first = await askedAfter(Duration.zero);
    expect(
      controller.glanceSeries.from,
      DateTime.parse('2026-08-17T09:00:00.000Z'),
    );
    expect(await askedAfter(const Duration(minutes: 59)), first);
    expect(await askedAfter(const Duration(minutes: 1)), first + 1);
    expect(helper.requests.last.payload['from'], '2026-08-17T10:00:00.000Z');
    expect(await askedAfter(const Duration(minutes: 5)), first + 1);
    expect(notes, ['charts: asked again for 168 hours']);

    values.value = WindowValues.fromJson({'panel.charts_span': 24})!;
    await pumpEventQueue();
    final day = await askedAfter(Duration.zero);
    expect(await askedAfter(const Duration(hours: 5)), day);
    expect(
      controller.glanceSeries.from,
      now.subtract(const Duration(hours: 24)),
      reason: 'the buckets are the Overview\'s, the beginning is not',
    );
    expect(controller.chartSeries.from, isNull);
  });

  test('the hour and the day are kept apart', () async {
    final controller = await connected(
      now: DateTime.parse('2026-08-24T09:00:00.000Z'),
    );
    helper.reply(
      'query_host_series',
      hostSeriesJson(bucketSeconds: 60, buckets: [hostSeriesBucketJson()]),
    );
    await controller.refreshGlanceSeries();
    helper.reply('query_host_series', hostSeriesJson(buckets: const []));
    await controller.refreshHostSeries();

    expect(controller.glanceSeries.bucketSeconds, 60);
    expect(controller.glanceSeries.buckets, isNotEmpty);
    expect(controller.chartSeries.bucketSeconds, 300);
  });

  test('a controller that already shows an hour asks for it once', () async {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse('2026-08-24T09:00:00.000Z'),
      chartSpan: const Duration(hours: 1),
      speaksToHost: false,
    );
    addTearDown(controller.dispose);
    await controller.start();
    await pumpEventQueue();

    final asked = [
      for (final request in helper.requests)
        if (request.type == 'query_host_series') request.payload,
    ];
    expect(asked, hasLength(1));
    expect(asked.single['buckets'], 60);
    expect(controller.glanceIncidents, controller.chartIncidents);
  });

  test('opens on the section it is given', () {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      section: DashboardSection.alerts,
    );
    addTearDown(controller.dispose);
    expect(controller.section, DashboardSection.alerts);
  });

  /// The window hands in the console its centre showed last, over the page
  /// it showed before; the window says what the console shows from then on.
  test('opens on the console it is given, and a page takes its place', () {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      section: DashboardSection.alerts,
      centreJob: '975e0f1b',
    );
    addTearDown(controller.dispose);
    var told = 0;
    controller.addListener(() => told += 1);

    expect(controller.centreJob, '975e0f1b');
    expect(controller.section, DashboardSection.alerts);
    expect(controller.centreConsole, (job: '975e0f1b', tty: null));

    controller.reportCentreConsole(job: 'aaaa0001', tty: 'ttys010');
    controller.reportCentreConsole(job: 'aaaa0001', tty: 'ttys010');
    expect(controller.centreConsole, (job: 'aaaa0001', tty: 'ttys010'));
    expect(told, 1);

    controller.openSection(DashboardSection.settings);
    expect(controller.centreJob, isNull);
    expect(controller.centreConsole, (job: null, tty: null));
    controller.reportCentreConsole(job: 'aaaa0001', tty: 'ttys010');
    expect(controller.centreConsole, (job: null, tty: null));
  });

  /// Review focus 3: a job comes from a banner, a file and the host, and a
  /// name of another shape opens nothing.
  test('a console is shown only for a job name of the right shape', () {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      centreJob: '../../etc',
    );
    addTearDown(controller.dispose);

    expect(controller.centreJob, isNull);
    controller.showConsole('975E0F1B');
    controller.showConsole('975e0f1b; rm -rf ~');
    expect(controller.centreJob, isNull);

    controller.showConsole('975e0f1b');
    expect(controller.centreJob, '975e0f1b');
    expect(controller.section, DashboardSection.overview);
  });

  /// Decision 11 of `2026-10-17-new-session-dialog-plan.md`: a launch
  /// holds the centre over the section it was made over until it has a
  /// job; the job or a page asked for ends it.
  test('a launch holds the centre over its section until a job or '
      'a page', () {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      section: DashboardSection.alerts,
      centreJob: '975e0f1b',
    );
    addTearDown(controller.dispose);
    var told = 0;
    controller.addListener(() => told += 1);
    expect(controller.centreLaunches, isFalse);
    expect(controller.centreHoldsConsole, isTrue);

    controller.showLaunching();
    expect(controller.section, DashboardSection.alerts);
    expect(controller.centreJob, isNull);
    expect(controller.centreConsole, (job: null, tty: null));
    expect(
      (controller.centreLaunches, controller.centreHoldsConsole),
      (true, true),
    );
    expect(told, 1);

    controller.showConsole('ab12cd34');
    expect(controller.centreJob, 'ab12cd34');
    expect(controller.section, DashboardSection.alerts);
    expect(
      (controller.centreLaunches, controller.centreHoldsConsole),
      (false, true),
    );

    controller
      ..showLaunching()
      ..openSection(DashboardSection.overview);
    expect(
      (controller.centreLaunches, controller.centreHoldsConsole),
      (false, false),
    );
    expect(controller.section, DashboardSection.overview);
  });

  /// Task 41: a project's page over the section, as a console.
  test("a project's page takes the centre, and anything else takes it "
      'off', () {
    const folder = '~/dev/app';
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      section: DashboardSection.alerts,
      centreJob: '975e0f1b',
    );
    addTearDown(controller.dispose);
    var told = 0;
    controller.addListener(() => told += 1);

    controller.showProject(folder);
    expect(controller.centreProject, folder);
    expect(controller.centreJob, isNull);
    expect(controller.section, DashboardSection.alerts);
    expect(told, 1);
    controller.showProject(folder);
    expect(told, 1);

    controller.showConsole('975e0f1b');
    expect(controller.centreProject, isNull);
    controller.showProject(folder);
    controller.showTerminal('t0000000a');
    expect(controller.centreProject, isNull);
    controller.showProject(folder);
    controller.openSection(DashboardSection.overview);
    expect(controller.centreProject, isNull);

    AppController restore({String? job}) {
      final restored = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        centreJob: job,
        centreProject: folder,
      );
      addTearDown(restored.dispose);
      return restored;
    }

    expect(restore().centreProject, folder);
    expect(restore(job: '975e0f1b').centreProject, isNull);
  });

  test('a terminal takes the centre and its end goes back to the '
      'conversation it covered', () {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      section: DashboardSection.alerts,
      centreJob: '975e0f1b',
    );
    addTearDown(controller.dispose);
    controller.reportCentreConsole(job: 'ab12cd34', tty: 'ttys004');
    var told = 0;
    controller.addListener(() => told += 1);

    controller.showTerminal('t0000000a');
    expect(controller.centreTerminal, 't0000000a');
    expect(controller.centreJob, isNull);
    expect(controller.centreHoldsConsole, isFalse);
    expect(controller.section, DashboardSection.alerts);
    expect(told, 1);
    controller.showTerminal('t0000000a');
    expect(told, 1);

    controller.showTerminal('t0000000b');
    expect(controller.terminalClosed('t0000000a'), isNull);
    expect(controller.centreTerminal, 't0000000b');

    expect(controller.terminalClosed('t0000000b'), 'ab12cd34');
    expect(controller.centreTerminal, isNull);
    expect(controller.centreJob, 'ab12cd34');
    expect(controller.section, DashboardSection.alerts);
  });

  test('a terminal shown over a page goes back to the page, and a console '
      'or a page takes its place', () {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      section: DashboardSection.alerts,
    );
    addTearDown(controller.dispose);

    controller.showTerminal('t0000000a');
    expect(controller.terminalClosed('t0000000a'), isNull);
    expect(controller.centreTerminal, isNull);
    expect(controller.centreJob, isNull);
    expect(controller.section, DashboardSection.alerts);

    controller
      ..showTerminal('t0000000a')
      ..showConsole('975e0f1b');
    expect(controller.centreTerminal, isNull);
    expect(controller.centreJob, '975e0f1b');

    controller
      ..showTerminal('t0000000a')
      ..openSection(DashboardSection.settings);
    expect(controller.centreTerminal, isNull);

    controller
      ..showTerminal('t0000000a')
      ..showLaunching();
    expect(controller.centreTerminal, isNull);
    expect(controller.centreLaunches, isTrue);
  });

  test('the rows of the terminals are told only when they change', () {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
    );
    addTearDown(controller.dispose);
    var told = 0;
    controller.addListener(() => told += 1);
    const rows = [
      (
        id: 't0000000a',
        name: 'saqlume',
        folder: 'saqlume',
        running: null,
        asleep: false,
        facts: null,
      ),
      (
        id: 't0000000b',
        name: '~',
        folder: '~',
        running: 'flutter',
        asleep: false,
        facts: null,
      ),
    ];

    controller.reportTerminalRows(rows);
    controller.reportTerminalRows([...rows]);
    expect(controller.terminalRows, rows);
    expect(told, 1);

    controller.reportTerminalRows(const []);
    expect(controller.terminalRows, isEmpty);
    expect(told, 2);
  });

  /// Decision 11: «Close» under a launch that failed takes the centre back
  /// to the conversation it showed before the launch, even when a second
  /// launch came over the first.
  test('closing a launch goes back to the console it covered', () {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      section: DashboardSection.alerts,
      centreJob: '975e0f1b',
    );
    addTearDown(controller.dispose);
    // `←` and another conversation since the console was opened.
    controller.reportCentreConsole(job: 'ab12cd34', tty: 'ttys004');
    controller
      ..showLaunching()
      ..showLaunching();
    var told = 0;
    controller.addListener(() => told += 1);

    controller.closeLaunch();
    expect(controller.centreJob, 'ab12cd34');
    expect(
      (controller.centreLaunches, controller.centreHoldsConsole),
      (false, true),
    );
    expect(controller.section, DashboardSection.alerts);
    expect(told, 1);

    controller.closeLaunch();
    expect(controller.centreJob, 'ab12cd34');
    expect(told, 1);
  });

  /// Section 2 of `2026-10-18-launching-row-design.md`: the launches the
  /// window tells stand among the helper's rows until a row of their job
  /// comes, and their sections with them.
  test(
    'the window\'s launches stand among the rows until the helper\'s come',
    () async {
      final controller = await connected();
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'session-1',
              vendor: 'claude',
              jobId: 'ffff0000',
            ),
          ],
          settings: settingsJson(sessionSections: {'session-1': 'sec-2'}),
        ),
      );
      await pumpEventQueue();
      var told = 0;
      controller.addListener(() => told += 1);
      const launch = LaunchingSession(
        id: 'launch:1',
        folder: '/Users/owner/work/panel',
        name: 'panel',
        sectionId: 'sec-1',
        shown: true,
      );

      controller.reportLaunches(const [launch], home: '/Users/owner');
      controller.reportLaunches(const [launch], home: '/Users/owner');
      expect(told, 1);
      expect(
        [for (final row in controller.agentRows) row.id],
        ['session-1', 'launch:1'],
      );
      expect(controller.agentRows.last.cwd, '~/work/panel');
      expect(controller.placements, {
        'session-1': 'sec-2',
        'launch:1': 'sec-1',
      });
      expect(controller.centreLaunchRow, isNull);
      controller.showLaunching();
      expect(controller.centreLaunchRow, 'launch:1');

      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'session-1',
              vendor: 'claude',
              jobId: 'ffff0000',
            ),
            agentSessionJson(
              id: 'session-9',
              vendor: 'claude',
              jobId: 'ab12cd34',
            ),
          ],
          settings: settingsJson(sessionSections: {'session-1': 'sec-2'}),
        ),
      );
      await pumpEventQueue();
      controller.reportLaunches(const [
        LaunchingSession(
          id: 'launch:1',
          folder: '/Users/owner/work/panel',
          name: 'panel',
          job: 'ab12cd34',
          sectionId: 'sec-1',
          shown: true,
        ),
      ], home: '/Users/owner');
      expect(
        [for (final row in controller.agentRows) row.id],
        ['session-1', 'session-9'],
      );
      expect(controller.placements, {
        'session-1': 'sec-2',
        'session-9': 'sec-1',
      });
      expect(controller.centreLaunchRow, isNull);
    },
  );

  /// Task 289, the first review: «Закрыть» under a launch went back to the
  /// conversation alone, and a project's page, a task's page or a terminal
  /// the launch was made over was lost for the section.
  test('closing a launch goes back to the page, the project or the terminal '
      'it was made over', () {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      section: DashboardSection.settings,
    );
    addTearDown(controller.dispose);

    controller
      ..showProject('/Users/owner/work/panel')
      ..showLaunching()
      ..showLaunching()
      ..closeLaunch();
    expect(controller.centreProject, '/Users/owner/work/panel');
    expect(controller.centreLaunches, isFalse);

    const terminal = (
      id: 't1',
      name: 'zsh',
      folder: '~/work/panel',
      running: null,
      asleep: false,
      facts: null,
    );
    controller
      ..reportTerminalRows(const [terminal])
      ..showTerminal('t1')
      ..showLaunching();
    expect(controller.centreTerminal, isNull);
    controller.closeLaunch();
    expect(controller.centreTerminal, 't1');
    expect(controller.centreProject, isNull);

    // A terminal closed meanwhile is not come back to.
    controller
      ..showLaunching()
      ..reportTerminalRows(const [])
      ..closeLaunch();
    expect(controller.centreTerminal, isNull);
    expect(controller.centreJob, isNull);
    expect(controller.section, DashboardSection.settings);
  });

  /// Decision 11: with no console before it, the launch closed leaves the
  /// section. A console the launch covered once, and a page asked for since,
  /// is not come back to.
  test('closing a launch over a page goes back to the page', () {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      section: DashboardSection.settings,
    );
    addTearDown(controller.dispose);

    controller
      ..showLaunching()
      ..closeLaunch();
    expect(controller.centreJob, isNull);
    expect(
      (controller.centreLaunches, controller.centreHoldsConsole),
      (false, false),
    );
    expect(controller.section, DashboardSection.settings);

    controller
      ..showConsole('975e0f1b')
      ..showLaunching()
      ..openSection(DashboardSection.alerts)
      ..showLaunching()
      ..closeLaunch();
    expect(controller.centreJob, isNull);
    expect(controller.section, DashboardSection.alerts);
  });

  /// Section 7 of the design: at a cold start with no helper, Claude Code's
  /// own list stands in for the rows. Asked only while the helper does not
  /// answer, and never again once a snapshot has come, not even when that
  /// helper goes.
  test('asks Claude Code while the helper is away, and stops for good at the '
      'first snapshot', () async {
    helper.acceptsConnections = false;
    var asked = 0;
    final time = FakeAsync();
    final controller = time.run((_) {
      final controller = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => DateTime.parse(fixedCapturedAt),
        ticker: noTicker,
        fallback: FallbackAgents(
          home: '/Users/owner',
          ask: () async {
            asked += 1;
            return jsonEncode([
              {
                'kind': 'background',
                'id': '975e0f1b',
                'cwd': '/Users/owner/work/panel',
                'name': 'kj',
                'state': 'blocked',
              },
            ]);
          },
        ),
      );
      controller.start();
      return controller;
    });
    // As in «reconnection announces waiting only from a fresh snapshot»: the
    // transport crosses between the fake clock and real streams.
    Future<void> settle() async {
      for (var turn = 0; turn < 5; turn += 1) {
        time.flushMicrotasks();
        await pumpEventQueue();
      }
    }

    try {
      await settle();
      expect(controller.isConnected, isFalse);
      expect(asked, 1);
      expect(controller.fallbackRows.single.jobId, '975e0f1b');
      time.elapse(const Duration(seconds: 10));
      expect(asked, 3);

      // A helper that answers is about to publish: nothing more is asked,
      // and the rows stay until its snapshot comes.
      helper.acceptsConnections = true;
      helper.allowReconnect();
      await settle();
      expect(controller.isConnected, isTrue);
      time.elapse(const Duration(seconds: 10));
      expect(asked, 3);
      expect(controller.fallbackRows, hasLength(1));

      helper.publish(snapshotJson());
      await settle();
      expect(controller.fallbackRows, isEmpty);

      final gone = helper.breakConnection();
      await settle();
      await gone;
      time.flushMicrotasks();
      expect(controller.isConnected, isFalse);
      time.elapse(const Duration(seconds: 30));
      expect(asked, 3);
      expect(controller.fallbackRows, isEmpty);
    } finally {
      controller.dispose();
      time.flushMicrotasks();
    }
    expect(time.pendingTimers, isEmpty);
  });

  test('the chart window slides with the clock rather than growing', () async {
    // The series is asked for once, when the helper connects, and every sample
    // published since is folded into it. Nothing dropped what fell out of the
    // window behind, so the oldest bucket stayed where the connection left it
    // while the right edge followed the clock: after forty minutes the panel
    // was drawing an hour and forty, and the clock labels under it stepped from
    // a quarter of an hour to half an hour to keep their count.
    var now = DateTime.parse('2026-08-24T09:00:00.000Z');
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => now,
      chartSpan: const Duration(hours: 1),
    );
    addTearDown(controller.dispose);
    helper.reply(
      'query_host_series',
      hostSeriesJson(
        bucketSeconds: 60,
        buckets: [
          for (var minutes = 60; minutes > 0; minutes -= 1)
            hostSeriesBucketJson(
              start: now.subtract(Duration(minutes: minutes)).toIso8601String(),
            ),
        ],
      ),
    );

    await controller.start();
    await pumpEventQueue();
    expect(
      controller.processorSeries.buckets.first.start,
      DateTime.parse('2026-08-24T08:00:00.000Z'),
    );

    now = DateTime.parse('2026-08-24T09:40:00.000Z');
    helper.publish(snapshotJson(capturedAt: now.toIso8601String()));
    await pumpEventQueue();

    // An hour behind the newest reading, not an hour behind the connection.
    expect(
      controller.processorSeries.buckets.first.start,
      isNot(DateTime.parse('2026-08-24T08:00:00.000Z')),
      reason: 'the window still starts where the connection left it',
    );
    expect(
      controller.processorSeries.buckets.first.start,
      DateTime.parse('2026-08-24T08:40:00.000Z'),
    );
  });

  test('neither the chart nor the incidents go past what is kept', () async {
    var now = DateTime.parse('2026-08-24T09:00:00.000Z');
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => now,
      chartSpan: const Duration(hours: 6),
    );
    addTearDown(controller.dispose);
    helper.reply(
      'query_host_series',
      hostSeriesJson(
        bucketSeconds: 600,
        buckets: [
          for (var tens = 36; tens > 0; tens -= 1)
            hostSeriesBucketJson(
              start: now
                  .subtract(Duration(minutes: tens * 10))
                  .toIso8601String(),
            ),
        ],
      ),
    );
    await controller.start();
    await pumpEventQueue();
    helper.publish(snapshotJson(capturedAt: now.toIso8601String()));
    await pumpEventQueue();
    expect(
      controller.processorSeries.buckets.first.start,
      DateTime.parse('2026-08-24T03:00:00.000Z'),
    );

    // The owner keeps two hours of measurements and a week of incidents:
    // what was drawn of the rest is gone from the disk.
    helper.publish(
      snapshotJson(
        capturedAt: now.toIso8601String(),
        helperValues: {'history.samples_hours': 2, 'history.days': 7},
      ),
    );
    await pumpEventQueue();
    expect(
      controller.processorSeries.buckets.first.start,
      DateTime.parse('2026-08-24T07:00:00.000Z'),
    );
    await controller.refreshIncidents();
    expect(
      helper.requests
          .lastWhere((request) => request.type == 'query_incidents')
          .payload['from'],
      '2026-08-17T09:00:00.000Z',
    );
  });

  test('asks the incidents again when one recovers', () async {
    await connected();
    helper.publish(snapshotJson(incidents: [incidentJson()]));
    await pumpEventQueue();
    final before = helper.requests
        .where((request) => request.type == 'query_incidents')
        .length;

    // Recovery is how an incident leaves the snapshot. Nothing else announces
    // it, and the incident page is where it lives from then on.
    helper.publish(snapshotJson());
    await pumpEventQueue();

    expect(
      helper.requests
          .where((request) => request.type == 'query_incidents')
          .length,
      before + 1,
    );
  });

  test('asks for a month of incidents, newest first', () async {
    final controller = await connected(
      now: DateTime.parse('2026-08-24T09:00:00.000Z'),
    );
    helper.reply('query_incidents', {
      'incidents': [
        incidentJson(id: 'incident-2', openedAt: '2026-08-24T08:00:00.000Z'),
        incidentJson(id: 'incident-1', openedAt: '2026-08-01T08:00:00.000Z'),
      ],
    });

    await controller.refreshIncidents();

    final request = helper.requests.lastWhere(
      (request) => request.type == 'query_incidents',
    );
    expect(request.payload['from'], '2026-07-25T09:00:00.000Z');
    expect(request.payload['limit'], 200);
    expect(controller.pastIncidents.map((incident) => incident.id), [
      'incident-2',
      'incident-1',
    ]);
    expect(controller.knowsPastIncidents, isTrue);
  });

  test('says nothing it cannot know when the helper is older', () async {
    final controller = controllerAt(DateTime.parse(fixedCapturedAt));
    helper.refuse(
      'query_incidents',
      code: 'unknown_request',
      message: 'Unknown saqlume request type',
    );

    await controller.start();
    await pumpEventQueue();

    expect(controller.operationError, isNull);
    expect(controller.knowsPastIncidents, isFalse);
    expect(controller.pastIncidents, isEmpty);
  });

  test('folds live samples into the buckets they belong to', () async {
    final controller = controllerAt(DateTime.parse(fixedCapturedAt));
    helper.reply(
      'query_host_series',
      hostSeriesJson(
        buckets: [
          hostSeriesBucketJson(
            start: '2026-08-24T08:50:00.000Z',
            cpuPercentAverage: 10,
            cpuPercentPeak: 12,
          ),
          hostSeriesBucketJson(
            start: '2026-08-24T08:55:00.000Z',
            cpuPercentAverage: 20,
            cpuPercentPeak: 25,
          ),
        ],
      ),
    );
    await controller.start();
    await pumpEventQueue();

    // Two samples inside the bucket that starts at 09:00, which the stored
    // answer does not reach yet.
    helper.publish(
      snapshotJson(
        capturedAt: '2026-08-24T09:00:05.000Z',
        host: hostSampleJson(
          capturedAt: '2026-08-24T09:00:05.000Z',
          cpuPercent: 40,
        ),
      ),
    );
    helper.publish(
      snapshotJson(
        capturedAt: '2026-08-24T09:00:10.000Z',
        host: hostSampleJson(
          capturedAt: '2026-08-24T09:00:10.000Z',
          cpuPercent: 80,
        ),
      ),
    );
    await pumpEventQueue();

    final series = controller.processorSeries;
    expect(series.buckets.map((bucket) => bucket.start.toIso8601String()), [
      '2026-08-24T08:50:00.000Z',
      '2026-08-24T08:55:00.000Z',
      '2026-08-24T09:00:00.000Z',
    ]);
    final live = series.buckets.last;
    expect(live.sampleCount, 2);
    expect(live.cpuPercentAverage, 60);
    expect(
      live.cpuPercentPeak,
      80,
      reason: 'an average over five minutes must not swallow the spike',
    );
  });

  /// The memory chart is coloured by what the kernel felt, and the live tail is
  /// part of that chart. Left out, the colour ended wherever the last stored
  /// answer did — the owner saw an open incident under a calm-looking chart.
  test(
    'a live bucket carries the worst pressure the kernel felt in it',
    () async {
      final controller = controllerAt(DateTime.parse(fixedCapturedAt));
      helper.reply(
        'query_host_series',
        hostSeriesJson(
          buckets: [hostSeriesBucketJson(start: '2026-08-24T08:50:00.000Z')],
        ),
      );
      await controller.start();
      await pumpEventQueue();

      for (final (at, pressure) in [
        ('2026-08-24T09:00:05.000Z', 'normal'),
        ('2026-08-24T09:00:10.000Z', 'warning'),
        ('2026-08-24T09:00:15.000Z', 'normal'),
      ]) {
        helper.publish(
          snapshotJson(
            capturedAt: at,
            host: hostSampleJson(capturedAt: at, memoryPressure: pressure),
          ),
        );
      }
      await pumpEventQueue();

      expect(
        controller.processorSeries.buckets.last.memoryPressure,
        MemoryPressureLevel.warning,
        reason:
            'a moment of pressure inside the bucket is what the bucket says',
      );
    },
  );

  /// The machine block is drawn from the same series, and its two lanes are
  /// states rather than numbers: a state left out of the live fold does not go
  /// blank, it goes to its default and claims the machine was well. The owner
  /// spent an afternoon with the lid shut and the chart drew it open
  /// (2026-09-08), because this fold carried the load and not the lid.
  test('a live bucket carries measured heat, lid and network states', () async {
    final controller = controllerAt(DateTime.parse(fixedCapturedAt));
    helper.reply(
      'query_host_series',
      hostSeriesJson(
        buckets: [hostSeriesBucketJson(start: '2026-08-24T08:50:00.000Z')],
      ),
    );
    await controller.start();
    await pumpEventQueue();

    for (final (at, thermal, closed, network) in [
      ('2026-08-24T09:00:05.000Z', 'nominal', true, null),
      ('2026-08-24T09:00:10.000Z', 'serious', true, false),
      ('2026-08-24T09:00:15.000Z', 'nominal', false, true),
    ]) {
      helper.publish(
        snapshotJson(
          capturedAt: at,
          host: hostSampleJson(
            capturedAt: at,
            thermalState: thermal,
            lidClosed: closed,
            lidHeld: closed,
            hasNameService: network,
          ),
        ),
      );
    }
    await pumpEventQueue();

    final live = controller.processorSeries.buckets.last;
    expect(
      live.thermalState,
      ThermalLevel.serious,
      reason: 'a moment of heat inside the bucket is what the bucket says',
    );
    expect(
      live.lidClosed,
      isTrue,
      reason: 'the lid was shut inside this bucket',
    );
    expect(live.lidHeld, isTrue);
    expect(live.hasNameService, isFalse);
  });

  for (final (storedState, liveState, expected) in [
    (3, 1, 3),
    (1, 2, 2),
    (null, null, null),
  ]) {
    test(
      'live screen history preserves joint state $storedState with $liveState',
      () async {
        final controller = controllerAt(DateTime.parse(fixedCapturedAt));
        helper.reply(
          'query_host_series',
          hostSeriesJson(
            buckets: [
              {
                ...hostSeriesBucketJson(start: '2026-08-24T09:00:00.000Z'),
                'lid_display_state': storedState,
              },
            ],
          ),
        );
        await controller.start();
        await pumpEventQueue();
        helper.publish(
          snapshotJson(
            capturedAt: '2026-08-24T09:00:15.000Z',
            host: {
              ...hostSampleJson(capturedAt: '2026-08-24T09:00:15.000Z'),
              'lid_display_state': liveState,
            },
          ),
        );
        await pumpEventQueue();
        expect(
          controller.processorSeries.buckets.last.lidDisplayState?.index,
          expected,
        );
      },
    );
  }

  for (final storedNetwork in <bool?>[false, null, true]) {
    test('live network preserves stored bucket state $storedNetwork', () async {
      final controller = controllerAt(DateTime.parse(fixedCapturedAt));
      helper.reply(
        'query_host_series',
        hostSeriesJson(
          buckets: [
            hostSeriesBucketJson(
              start: '2026-08-24T09:00:00.000Z',
              hasNameService: storedNetwork,
            ),
          ],
        ),
      );
      await controller.start();
      await pumpEventQueue();
      helper.publish(
        snapshotJson(
          capturedAt: '2026-08-24T09:00:15.000Z',
          host: hostSampleJson(
            capturedAt: '2026-08-24T09:00:15.000Z',
            hasNameService: true,
          ),
        ),
      );
      await pumpEventQueue();
      expect(
        controller.processorSeries.buckets.last.hasNameService,
        storedNetwork,
      );
    });
  }

  test('falls back to the hour when the helper has no series route', () async {
    final controller = controllerAt(DateTime.parse(fixedCapturedAt));
    helper.refuse(
      'query_host_series',
      code: 'unknown_request',
      message: 'Unknown saqlume request type',
    );
    helper.reply(
      'query_history',
      historyPageJson(hostSamples: [hostSampleJson(cpuPercent: 33)]),
    );

    await controller.start();
    await pumpEventQueue();

    // An older helper is not a failure the owner has to read about; the chart
    // simply covers what that helper can answer.
    expect(controller.operationError, isNull);
    expect(controller.processorSeries.buckets, hasLength(1));
    expect(controller.processorSeries.buckets.single.cpuPercentAverage, 33);
    expect(controller.processorSeries.bucketSeconds, 5);
  });

  test('puts stored and live samples on one trail', () async {
    final controller = controllerAt(DateTime.parse(fixedCapturedAt));
    helper.reply(
      'query_history',
      historyPageJson(
        hostSamples: [
          hostSampleJson(capturedAt: '2026-08-24T08:59:50.000Z'),
          hostSampleJson(capturedAt: '2026-08-24T08:59:55.000Z'),
        ],
      ),
    );
    await controller.start();
    await pumpEventQueue();
    helper.publish(snapshotJson());
    await pumpEventQueue();

    expect(
      controller.hostTrail.map((sample) => sample.capturedAt.toIso8601String()),
      [
        '2026-08-24T08:59:50.000Z',
        '2026-08-24T08:59:55.000Z',
        '2026-08-24T09:00:00.000Z',
      ],
    );
  });

  /// The live tail of the chart is folded here, not by the helper, and the
  /// orange line stopped where the helper's history ended because the fold
  /// dropped compressed memory on the floor.
  test(
    'a live bucket carries compressed memory like the memory in use',
    () async {
      final controller = await connected();
      const mib = 1024 * 1024;

      helper.publish(
        snapshotJson(
          host: hostSampleJson(
            capturedAt: '2026-08-24T09:00:00.000Z',
            memoryCompressedBytes: 3000 * mib,
          ),
        ),
      );
      await pumpEventQueue();
      helper.publish(
        snapshotJson(
          host: hostSampleJson(
            capturedAt: '2026-08-24T09:00:05.000Z',
            memoryCompressedBytes: 5000 * mib,
          ),
        ),
      );
      await pumpEventQueue();

      final live = controller.processorSeries.buckets.last;
      expect(live.memoryCompressedBytesAverage, 4000 * mib);
      expect(live.memoryCompressedBytesPeak, 5000 * mib);
    },
  );

  test('carries a stop through both of its stages', () async {
    final controller = await connected();
    helper.reply('prepare_stop', {
      'id': 'challenge-1',
      'state': 'ready',
      'reason': null,
      'channel': 'local',
      'operation': 'graceful',
      'summary': {'process_count': 3, 'resident_bytes': 1024},
      'expires_at': '2026-08-24T09:01:00.000Z',
    });
    helper.reply('confirm_stop', {
      'id': 'result-1',
      'operation': 'graceful',
      'state': 'partial',
      'reason': null,
      'exited': [
        {'pid': 100, 'start_time': 1, 'uid': 501},
      ],
      'remaining': [
        {'pid': 101, 'start_time': 2, 'uid': 501},
      ],
      'exclusions': <Object?>[],
      'signal_attempts': <Object?>[],
    });

    final challenge = await controller.prepareStop('session-1');
    // The shape carries the invariant now: a ready challenge has an identifier
    // and a summary, and nothing has to check that it does.
    final ready = challenge! as StopChallengeReady;
    expect(ready.summary.processCount, 3);

    final result = await controller.confirmStop(ready.id);
    expect(result?.remaining.single.pid, 101);
    expect((result! as StopCarriedOut).canEscalate, isTrue);
  });

  /// The host says what it could not do, and it says it in English: the words
  /// on this side belong to the panel, because the panel is what knows the
  /// language. The code is what crosses the channel.
  test('a refusal from the host is said in the owner\'s language', () async {
    final controller = await connected();
    helper.publish(snapshotJson(settings: settingsJson(language: 'ru')));
    await pumpEventQueue();
    host.fail(
      'registerHelper',
      PlatformException(
        code: 'registration_failed',
        message:
            'saqlume could not register its background helper. '
            'Open Login Items in System Settings, allow saqlume, and try again.',
      ),
    );

    await controller.registerHelper();
    await pumpEventQueue();

    expect(controller.operationError, startsWith('saqlume не смог'));
  });

  /// The words were written down as said before they were said, so a host
  /// that was not listening yet — the channel is served a moment after the
  /// window opens, and the host itself retries for exactly that reason — left
  /// the menus in English, with nothing left to correct them.
  test('menu words the host refused are offered again', () async {
    host.fail(
      'setMenuWords',
      PlatformException(code: 'bad_arguments', message: 'no'),
    );
    await connected();

    helper.publish(snapshotJson(agents: [agentSessionJson()]));
    await pumpEventQueue();
    final refused = _menuWords(host).length;
    expect(refused, isPositive);

    host.worksAgain('setMenuWords');
    helper.publish(snapshotJson(agents: [agentSessionJson()]));
    await pumpEventQueue();
    helper.publish(snapshotJson(agents: [agentSessionJson()]));
    await pumpEventQueue();

    // Once more, and only once: the attempt that landed is something said.
    expect(_menuWords(host), hasLength(refused + 1));
  });

  /// The agent-capabilities review saw a second, same ask go out while the
  /// first was still on its way: it was written down only once the host
  /// answered. It is written down as asked since 2026-10-30.
  test('the same words are not said again while the host has not '
      'answered the first', () async {
    host.hold('setMenuWords');
    await connected();

    helper.publish(snapshotJson(agents: [agentSessionJson()]));
    await pumpEventQueue();
    final said = _menuWords(host).length;
    helper.publish(snapshotJson(agents: [agentSessionJson()]));
    await pumpEventQueue();

    expect(_menuWords(host), hasLength(said));
    host.letGo('setMenuWords');
    await pumpEventQueue();
    expect(_menuWords(host), hasLength(said));
  });

  /// Review focus 5: a language change at the open window relabels the
  /// menus, without a restart.
  test('the menus\' words follow the language', () async {
    await connected();
    Map<Object?, Object?> lastWords() =>
        host.calls.lastWhere((call) => call.method == 'setMenuWords').arguments
            as Map<Object?, Object?>;

    helper.publish(snapshotJson(settings: settingsJson(language: 'en')));
    await pumpEventQueue();
    expect(lastWords()['viewOverview'], 'Overview');
    expect(lastWords().containsKey('viewLeftPanel'), isFalse);
    expect(lastWords()['viewPreferences'], 'Settings…');
    expect(lastWords()['viewFile'], 'File');
    expect(lastWords()['viewNewSession'], 'New Session…');
    expect(lastWords()['viewNewSessionInFolder'], 'New Session in Folder');
    expect(lastWords()['viewTerminal'], 'Terminal');
    expect(lastWords()['viewAnimation'], 'Animation');
    expect(lastWords()['viewSigns'], 'Signs');
    expect(lastWords()['viewRobots'], 'Robots');
    expect(lastWords()['viewCups'], 'Cups');
    expect(lastWords()['menuBar'], containsPair('edit', 'Edit'));
    expect(lastWords()['menuBar'], containsPair('minimize', 'Minimize'));

    helper.publish(snapshotJson(settings: settingsJson(language: 'ru')));
    await pumpEventQueue();
    expect(lastWords()['viewOverview'], 'Обзор');
    // The right panel's tabs in the words of their buttons.
    expect(lastWords()['viewHealth'], 'Здоровье');
    expect(lastWords()['viewSource'], 'Git');
    expect(lastWords()['viewTracker'], 'Трекер');
    expect(lastWords()['viewPreferences'], 'Настройки…');
    expect(lastWords()['viewFile'], 'Файл');
    expect(lastWords()['viewNewSession'], 'Новая сессия…');
    expect(lastWords()['viewNewSessionInFolder'], 'Новая сессия в папке');
    expect(lastWords()['viewTerminal'], 'Терминал');
    expect(lastWords()['viewAnimation'], 'Анимация');
    expect(lastWords()['viewSigns'], 'Значки');
    expect(lastWords()['viewRobots'], 'Роботы');
    expect(lastWords()['viewCups'], 'Чашки');
    // macOS's own words, as its other apps say them.
    expect(lastWords()['menuBar'], containsPair('edit', 'Правка'));
    expect(lastWords()['menuBar'], containsPair('copy', 'Скопировать'));
    expect(
      lastWords()['menuBar'],
      containsPair('minimize', 'Убрать в\u00a0Dock'),
    );
    expect(lastWords()['menuBar'], containsPair('findNext', 'Найти далее'));
    expect(lastWords()['menuBar'], hasLength(23));
  });

  test('the machine\'s colour follows the snapshot\'s incidents', () async {
    final controller = await connected();

    // Agents at work are not an incident: by the owner's word of 2026-10-14
    // the colour speaks of incidents only.
    helper.publish(snapshotJson(agents: [agentSessionJson()]));
    await pumpEventQueue();
    expect(controller.machineAppearance, StatusAppearance.healthy);

    helper.publish(snapshotJson(incidents: [incidentJson()]));
    await pumpEventQueue();
    expect(controller.machineAppearance, StatusAppearance.warning);

    helper.publish(
      snapshotJson(incidents: [incidentJson(severity: 'critical')]),
    );
    await pumpEventQueue();
    expect(controller.machineAppearance, StatusAppearance.critical);

    // The helper lists the open incidents by id, so a warning may stand
    // before a critical one; the critical one still says it (the review of
    // task 54 by codex, 2026-12-03).
    helper.publish(
      snapshotJson(
        incidents: [
          incidentJson(id: 'incident-1'),
          incidentJson(id: 'incident-2', severity: 'critical'),
        ],
      ),
    );
    await pumpEventQueue();
    expect(controller.machineAppearance, StatusAppearance.critical);

    helper.publish(snapshotJson(agents: [agentSessionJson()]));
    await pumpEventQueue();
    expect(
      controller.machineAppearance,
      StatusAppearance.healthy,
      reason: 'the incident closed',
    );

    await helper.breakConnection();
    await pumpEventQueue();
    expect(controller.machineAppearance, StatusAppearance.disconnected);

    expect(controller.snapshot, isNotNull);
  });

  /// Subscribing brings no snapshot: the next cycle does. Until it comes the
  /// one in hand is the lost connection's, and a block wearing the
  /// machine's colour is not told that machine is well, or ill (the review
  /// of task 54 by codex, 2026-12-03).
  test('after a reconnection the machine\'s colour waits for the first '
      'snapshot of the new connection', () async {
    final controller = await connected();
    helper.publish(snapshotJson());
    await pumpEventQueue();
    expect(controller.machineAppearance, StatusAppearance.healthy);

    await helper.breakConnection();
    await pumpEventQueue();
    expect(controller.machineAppearance, StatusAppearance.disconnected);

    helper.acceptsConnections = true;
    helper.allowReconnect();
    for (var turn = 0; turn < 5; turn += 1) {
      await pumpEventQueue();
    }
    expect(controller.isConnected, isTrue);
    expect(controller.snapshot, isNotNull, reason: 'the old one is kept');
    expect(controller.machineAppearance, StatusAppearance.disconnected);

    helper.publish(
      snapshotJson(incidents: [incidentJson(severity: 'critical')]),
    );
    await pumpEventQueue();
    expect(controller.machineAppearance, StatusAppearance.critical);
  });

  /// The robot of the status bar, by the owner's picks of 2026-10-19: the
  /// dot is the system, the robot is what his agents do, the loudest of them.
  test('tells the status bar what the agents are doing', () async {
    final controller = await connected();
    Map<String, Object?> session(
      String id,
      String state, {
      String? attention,
      String? startedBy,
    }) => agentSessionJson(
      id: id,
      state: state,
      waitingSince: state.startsWith('waiting')
          ? '2026-08-24T08:30:00.000Z'
          : null,
      attention: attention,
      startedBy: startedBy,
    );
    void publish(
      List<Map<String, Object?>> agents, {
      List<Map<String, Object?>> incidents = const [],
      List<String>? muted,
    }) => helper.publish(
      snapshotJson(
        agents: agents,
        incidents: incidents,
        settings: settingsJson(language: 'en', mutedSessions: muted),
      ),
    );

    publish([session('a', 'idleInferred')]);
    await pumpEventQueue();
    expect(controller.statusAgents.name, 'none');

    publish([session('a', 'idleInferred'), session('b', 'working')]);
    await pumpEventQueue();
    expect(controller.statusAgents.name, 'working');

    publish(
      [
        session('b', 'working'),
        session('c', 'waitingInput', attention: 'seen'),
      ],
      incidents: [incidentJson()],
    );
    await pumpEventQueue();
    // The incident does not wake the robot or put it to sleep.
    expect(controller.statusAgents.name, 'waiting');

    publish([
      session('c', 'waitingInput', attention: 'seen'),
      session('d', 'waitingPermission', attention: 'unseen'),
    ]);
    await pumpEventQueue();
    expect(controller.statusAgents.name, 'calling');

    // A program's session and one he stopped watching are lights he can do
    // nothing about.
    publish(
      [
        session('e', 'working', startedBy: 'program'),
        session('f', 'waitingInput', attention: 'unseen'),
      ],
      muted: ['f'],
    );
    await pumpEventQueue();
    expect(controller.statusAgents.name, 'none');

    // A turn ended on the review the app runs (task 390) is work, as its
    // row's robot says, whatever the agent's last word: the robot here
    // slept, and a press on it opened nothing (the codex review of
    // 2026-12-18).
    publish([
      session('g', 'waitingInput', attention: 'unseen')..['reviewing'] = true,
    ]);
    await pumpEventQueue();
    expect(controller.snapshot!.agents.single.reviewing, isTrue);
    expect(controller.statusAgents.name, 'working');
    expect(controller.statusAgentsSession, 'g');

    // No helper, no robot at work: it would be a guess.
    publish([session('b', 'working')]);
    await pumpEventQueue();
    expect(controller.statusAgents.name, 'working');
    await helper.breakConnection();
    await pumpEventQueue();
    expect(controller.statusAgents.name, 'none');
  });

  group('a banner when an agent starts waiting', () {
    Map<String, Object?> waiting({
      String id = 'session-1',
      String since = '2026-08-24T08:30:00.000Z',
      String state = 'waitingInput',
      String attention = 'unseen',
      String? startedBy,
      String? tty,
      String? jobId,
      bool? own,
      int? pid = 4242,
      String? threadId,
      String? turnFailure,
    }) => agentSessionJson(
      id: id,
      name: 'kj',
      state: state,
      waitingSince: since,
      turnFailure: turnFailure,
      attention: attention,
      startedBy: startedBy,
      tty: tty,
      jobId: jobId,
      own: own,
      pid: pid,
      threadId: threadId,
    );

    void waitingTest(
      String name,
      void Function(FakeAsync time, AppController controller) body, {
      bool speaksToHost = true,
      List<String>? delivered,
      bool deliveredSilent = false,
      WindowValues values = const WindowValues(),
    }) {
      test(name, () {
        fakeAsync((time) {
          // What the notification centre still holds from a window before
          // this one: it keeps banners across launches, the set of episodes
          // told about does not.
          if (delivered != null) {
            host.reply('deliveredNotifications', delivered);
          }
          if (deliveredSilent) host.hold('deliveredNotifications');
          final controller = AppController(
            client: HelperClient(
              transport: helper,
              delay: helper.waitBeforeReconnect,
            ),
            clock: time.getClock(DateTime.parse(fixedCapturedAt)).now,
            speaksToHost: speaksToHost,
            values: ValueNotifier(values),
          );
          controller.start();
          time.flushMicrotasks();
          try {
            body(time, controller);
          } finally {
            controller.close();
            time.flushMicrotasks();
          }
          expect(time.pendingTimers, isEmpty);
        });
      });
    }

    for (final state in ['waitingInput', 'waitingPermission']) {
      waitingTest(
        '$state already confirmed by the helper gets an immediate banner',
        (time, _) {
          helper.publish(snapshotJson(agents: [waiting(state: state)]));
          time.flushMicrotasks();
          final banners = _banners(host);
          expect(banners, hasLength(1));
          expect(banners.single['title'], 'kj');
          expect(banners.single['body'], 'waits for you');
          expect(banners.single['id'], 'session-1@2026-08-24T08:30:00.000Z');
          helper.publish(snapshotJson(agents: [waiting(state: state)]));
          time.elapse(const Duration(seconds: 30));
          expect(_banners(host), hasLength(1));
        },
      );
    }

    // Task 390: a session whose turn ended on the review the app runs waits
    // for the review, not for the owner; once the review is over the wait is
    // the owner's, and so is the banner.
    waitingTest('a session waiting for the review the app runs is not called, '
        'and is once the review is over', (time, _) {
      Map<String, Object?> reviewing() => {...waiting(), 'reviewing': true};
      helper.publish(snapshotJson(agents: [reviewing()]));
      time.flushMicrotasks();
      helper.publish(snapshotJson(agents: [reviewing()]));
      time.elapse(const Duration(seconds: 30));
      expect(_banners(host), isEmpty);

      helper.publish(snapshotJson(agents: [waiting()]));
      time.flushMicrotasks();
      expect(_banners(host), hasLength(1));
      helper.publish(snapshotJson(agents: [reviewing()]));
      time.flushMicrotasks();
      expect(_withdrawn(host), [_banners(host).single['id']]);
    });

    // A turn an API error ended says what ended it, in the four words the
    // owner's next move tells apart; an unknown kind is the connection's.
    for (final (kind, body) in [
      ('server_error', 'turn broke off: connection lost, turn unfinished'),
      (
        'a_kind_of_tomorrow',
        'turn broke off: connection lost, turn unfinished',
      ),
      ('rate_limit', 'turn broke off: usage limit'),
      ('billing_error', 'turn broke off: account sign-in'),
      ('model_not_found', 'turn broke off: request refused'),
      // Task 189: a turn Claude Code cut, and another session's stop.
      ('interrupt.permission_denied', 'turn broke off: permission denied'),
      ('interrupt.other', 'Claude Code cut the turn'),
      ('interrupt.session', 'another session stopped the turn'),
    ]) {
      waitingTest('a turn ended by $kind says so in the banner', (time, _) {
        helper.publish(snapshotJson(agents: [waiting(turnFailure: kind)]));
        time.flushMicrotasks();
        expect(_banners(host).single['body'], body);
      });
    }

    // The file's `idle` read a cycle before the `StopFailure` that names it:
    // the same episode, its banner said again with the kind, without a
    // second sound (the codex review of task 130, 2026-12-06).
    waitingTest('a kind that comes after the wait was told says it quietly '
        'in the same banner', (time, _) {
      helper.publish(snapshotJson(agents: [waiting()]));
      time.flushMicrotasks();
      helper.publish(
        snapshotJson(agents: [waiting(turnFailure: 'rate_limit')]),
      );
      time.flushMicrotasks();
      helper.publish(
        snapshotJson(agents: [waiting(turnFailure: 'rate_limit')]),
      );
      time.flushMicrotasks();
      final banners = _banners(host);
      expect(
        [for (final banner in banners) banner['body']],
        ['waits for you', 'turn broke off: usage limit'],
      );
      expect(banners.first['id'], banners.last['id']);
      expect(banners.first.containsKey('quiet'), isFalse);
      expect(banners.last['quiet'], isTrue);
    });

    // Task 390: a review nobody is left to run, which does not begin again
    // by itself, is said once, and taken back once it begins again; one
    // that goes or waits for a known time says nothing.
    waitingTest('a review nobody is left to run is said once, and taken back '
        'once it begins again', (time, controller) {
      TrackerItem item(int number, Map<String, Object?> run) =>
          TrackerItem.fromJson({
            'number': number,
            'folder': '$number-task',
            'title': 'Task $number',
            'status': 'working',
            'review_run': {
              'id': 'r$number',
              'stage': 'review',
              'brief': 2,
              'since': '2026-12-17T15:40:00+05:00',
              ...run,
            },
          });
      final stuck = item(7, {
        'phase': 'waiting',
        'out': [
          {
            'agent': {'vendor': 'codex'},
            'why': 'login',
          },
          {
            'agent': {'vendor': 'claude'},
            'why': 'crashed',
          },
        ],
      });
      final others = [
        item(8, {'phase': 'reviewer'}),
        item(9, {'phase': 'waiting', 'until': '2026-12-17T18:40:00+05:00'}),
        item(10, {'phase': 'stopped'}),
      ];
      controller.announceStuckReviews('/p', [stuck, ...others]);
      controller.announceStuckReviews('/p', [stuck, ...others]);
      time.flushMicrotasks();
      final banner = _banners(host).single;
      final id = banner['id']! as String;
      expect(
        id,
        startsWith('review:${trackerTabPath('/p', TrackerNumber(7))}@r7@'),
      );
      expect(banner['title'], '#7 Task 7');
      expect(
        banner['body'],
        'Nobody is left to run the review: codex: not logged in, '
        'claude: crashed. Press Try again in the task.',
      );
      expect(banner['item'], trackerTabPath('/p', TrackerNumber(7)));
      expect(_withdrawn(host), isEmpty);

      controller.announceStuckReviews('/p', [
        item(7, {'phase': 'reviewer'}),
        ...others,
      ]);
      time.flushMicrotasks();
      expect(_withdrawn(host), [id]);
      expect(_banners(host), hasLength(1));
    });

    // Task 632: the result was there for an hour, the session at rest did not
    // hear of it, and nobody called the owner. One banner says it, in the
    // place of the wait's own, a job going on under the session or not. A
    // draft the owner left there is a visit: it had the wait seen already.
    for (final (job, seen) in [(false, false), (false, true), (true, false)]) {
      waitingTest('a result its session does not hear is said once, and taken '
          'back once it hears${job ? ', over a job' : ''}'
          '${seen ? ', the wait seen before' : ''}', (time, _) {
        Map<String, Object?> row({bool unheard = false}) => {
          ...waiting(),
          if (seen) 'attention': 'seen',
          if (job) ...{'state': 'backgroundJob', 'attention': null},
          if (unheard) 'review_unheard': true else 'reviewing': !job,
        };
        helper.publish(snapshotJson(agents: [row()]));
        time.flushMicrotasks();
        expect(_banners(host), isEmpty);

        for (var i = 0; i < 2; i++) {
          helper.publish(snapshotJson(agents: [row(unheard: true)]));
          time.flushMicrotasks();
        }
        final banner = _banners(host).single;
        expect(
          banner['body'],
          'The review of its task is done, but the result cannot be typed '
          'into its console. Write to it, or clear the draft there.',
        );

        helper.publish(
          snapshotJson(
            agents: [
              {...waiting(), 'state': 'working', 'attention': null},
            ],
          ),
        );
        time.flushMicrotasks();
        expect(_withdrawn(host), [banner['id']]);
      });
    }

    // What is wrong in the settings file (task 558).
    Map<String, Object?> wrong(String id, {bool announced = false}) => {
      'id': id,
      'count': 1,
      'kind': 'unknown',
      'line': 5,
      'key': 'runs.atonce',
      'announced': announced,
    };
    List<Object?> toldSettings() => [
      for (final request in helper.requests)
        if (request.type == 'settings_problems_announced')
          request.payload['id'],
    ];

    waitingTest('a wrong line of the settings file is said once and taken back '
        'when it is put right', (time, _) {
      helper.reply('settings_problems_announced', const <String, Object?>{});
      for (var i = 0; i < 2; i++) {
        helper.publish(snapshotJson(settingsProblems: wrong('one')));
        time.flushMicrotasks();
      }
      final banner = _banners(host).single;
      expect(banner['id'], 'settings:one');
      expect(banner['title'], 'Unknown setting');
      expect(
        banner['body'],
        'settings.conf, line 5: runs.atonce. It changes nothing.',
      );
      expect(toldSettings(), everyElement('one'));

      // Another mistake takes the place of the first.
      helper.publish(snapshotJson(settingsProblems: wrong('two')));
      time.flushMicrotasks();
      expect(_withdrawn(host), ['settings:one']);
      expect(_banners(host), hasLength(2));
      helper.publish(snapshotJson());
      time.flushMicrotasks();
      expect(_withdrawn(host), ['settings:one', 'settings:two']);
    });

    waitingTest('a wrong line told before is not told again', (time, _) {
      helper.publish(
        snapshotJson(settingsProblems: wrong('one', announced: true)),
      );
      time.flushMicrotasks();
      expect(_banners(host), isEmpty);
      expect(toldSettings(), isEmpty);
      expect(_withdrawn(host), ['settings:gone']);
    }, delivered: ['settings:one', 'settings:gone']);

    // The calls about the limits of Claude and codex (task 446).
    Map<String, Object?> limitFact(
      String code,
      String limit,
      int used, {
      num? until,
    }) => {
      'reason': {
        'code': code,
        'program': 'c1',
        'limit': limit,
        'until': ?until,
      },
      'measurements': [
        {'subject': 'limitUsed', 'unit': 'percentOfLimit', 'number': used},
      ],
    };
    Map<String, Object?> limitCall(
      String id,
      String kind,
      List<Object?> facts, {
      bool announced = false,
      bool quiet = false,
    }) => {
      'id': id,
      'kind': kind,
      'facts': facts,
      'announced': announced,
      'quiet': quiet,
    };
    const low = 'claude:c1/seven_day@1@1787560200';
    const reset = 'claude:c1@reset@1787560200';
    List<Object?> shownLimits() => [
      for (final request in helper.requests)
        if (request.type == 'limit_calls_announced') request.payload['ids'],
    ];

    waitingTest('a limit running out is said once, opens the incidents, and is '
        'taken back when it stands no more', (time, _) {
      helper.reply('limit_calls_announced', const <String, Object?>{});
      final call = limitCall(low, 'low', [
        limitFact('limitLow', 'seven_day', 91),
      ]);
      helper.publish(snapshotJson(limitCalls: [call]));
      helper.publish(snapshotJson(limitCalls: [call]));
      time.flushMicrotasks();
      helper.publish(snapshotJson(limitCalls: [call]));
      time.flushMicrotasks();

      final banner = _banners(host).single;
      expect(banner['id'], 'limit:$low');
      expect(banner['title'], 'Limit running out');
      expect(banner['body'], 'c1: the weekly limit is 91% used');
      expect(banner['section'], DashboardSection.alerts.name);
      expect(banner['quiet'], isNull);
      expect(shownLimits(), isNotEmpty);
      expect(shownLimits(), everyElement([low]));
      expect(_withdrawn(host), isEmpty);

      helper.publish(snapshotJson(limitCalls: const []));
      time.flushMicrotasks();
      expect(_withdrawn(host), ['limit:$low']);
    });

    waitingTest('a limit used up says so, and one short of it does not', (
      time,
      _,
    ) {
      helper.reply('limit_calls_announced', const <String, Object?>{});
      helper.publish(
        snapshotJson(
          limitCalls: [
            limitCall('a@2@1', 'critical', [
              limitFact('limitLow', 'five_hour', 100),
            ]),
            limitCall('b@2@1', 'critical', [
              limitFact('limitLow', 'five_hour', 95),
            ]),
          ],
        ),
      );
      time.flushMicrotasks();
      expect(
        [for (final banner in _banners(host)) banner['title']],
        ['Limit used up', 'Limit almost used up'],
      );
    });

    waitingTest('a reset says each limit on its line and stays', (time, _) {
      helper.reply('limit_calls_announced', const <String, Object?>{});
      helper.publish(
        snapshotJson(
          limitCalls: [
            limitCall(reset, 'reset', [
              limitFact('limitReset', 'seven_day', 97),
              limitFact('limitReset', 'model:Fable', 82),
            ]),
          ],
        ),
      );
      time.flushMicrotasks();
      helper.publish(snapshotJson(limitCalls: const []));
      time.flushMicrotasks();

      final banner = _banners(host).single;
      expect(banner['id'], 'limit-reset:$reset');
      expect(banner['title'], 'Limit reset');
      expect((banner['body'] as String).split('\n'), hasLength(2));
      expect(banner['section'], isNull);
      expect(_withdrawn(host), isEmpty);
    });

    waitingTest(
      'a banner of the window before is not said again, only reported',
      (time, _) {
        helper.reply('limit_calls_announced', const <String, Object?>{});
        helper.publish(
          snapshotJson(
            limitCalls: [
              limitCall(low, 'low', [limitFact('limitLow', 'seven_day', 91)]),
            ],
          ),
        );
        time.flushMicrotasks();
        expect(_banners(host), isEmpty);
        expect(shownLimits(), [
          [low],
        ]);
        expect(_withdrawn(host), ['limit:gone']);
      },
      delivered: ['limit:$low', 'limit:gone', 'limit-reset:old'],
    );

    waitingTest('what the helper knows as shown is not shown again', (time, _) {
      helper.publish(
        snapshotJson(
          limitCalls: [
            limitCall(low, 'low', [
              limitFact('limitLow', 'seven_day', 91),
            ], announced: true),
          ],
        ),
      );
      time.flushMicrotasks();
      expect(_banners(host), isEmpty);
      expect(shownLimits(), isEmpty);
    });

    for (final standing in [true, false]) {
      waitingTest(
        'a line added to a reset ${standing ? 'takes the place of the banner '
                  'without a sound' : 'does not bring back a banner put away'}',
        (time, _) {
          helper.reply('limit_calls_announced', const <String, Object?>{});
          helper.publish(
            snapshotJson(
              limitCalls: [
                limitCall(reset, 'reset', [
                  limitFact('limitReset', 'seven_day', 97),
                  limitFact('limitReset', 'model:Fable', 82),
                ], quiet: true),
              ],
            ),
          );
          time.flushMicrotasks();
          expect([
            for (final banner in _banners(host)) banner['quiet'],
          ], standing ? [true] : isEmpty);
          expect(shownLimits(), [
            [reset],
          ]);
        },
        delivered: [if (standing) 'limit-reset:$reset'],
      );
    }

    waitingTest('a banner the host refused is tried again', (time, _) {
      helper.reply('limit_calls_announced', const <String, Object?>{});
      host.fail('postNotification', PlatformException(code: 'refused'));
      final call = limitCall(low, 'low', [
        limitFact('limitLow', 'seven_day', 91),
      ]);
      helper.publish(snapshotJson(limitCalls: [call]));
      time.flushMicrotasks();
      expect(shownLimits(), isEmpty);

      host.worksAgain('postNotification');
      helper.publish(snapshotJson(limitCalls: [call]));
      time.flushMicrotasks();
      expect(_banners(host), hasLength(2));
      expect(shownLimits(), [
        [low],
      ]);
    });

    // The periodic tasks of the helper's summary (task 84): one banner a
    // task, its most important end with how many more, then all marked.
    Map<String, Object?> routine({
      Map<String, Object?>? unannounced,
      int others = 0,
      String? through,
      String? next,
      String? phase,
    }) => {
      'project': '/p',
      'key': 'watch',
      'title': 'Watch',
      'status': 'open',
      'runner': 'command',
      'rule': 'every 30m',
      'next': ?next,
      'phase': ?phase,
      'unannounced': ?unannounced,
      'unannounced_others': others,
      'unannounced_through': ?through,
    };
    Map<String, Object?> end(String id, String outcome, {String? why}) => {
      'id': id,
      'started': '2026-08-24T08:00:00Z',
      'ended': '2026-08-24T08:01:00Z',
      'by': 'schedule',
      'outcome': outcome,
      'report': outcome == 'found' ? '2 new issues' : '',
      'why': ?why,
      'announced': false,
    };
    List<Object?> announced() => [
      for (final request in helper.requests)
        if (request.type == 'routine_announced') request.payload,
    ];

    waitingTest("a periodic task's most important end is said once, with "
        'how many more, opens its tab and marks them all', (time, _) {
      helper.reply('routine_announced', const <String, Object?>{});
      final found = routine(
        unannounced: end('watch-7', 'found'),
        others: 2,
        through: 'watch-9',
      );
      helper.publish(snapshotJson()..['routine_tasks'] = [found]);
      time.flushMicrotasks();
      helper.publish(snapshotJson()..['routine_tasks'] = [found]);
      time.flushMicrotasks();

      final banner = _banners(host).single;
      expect(
        banner['id'],
        'periodic:${trackerTabPath('/p', const TrackerRoutineKey('watch'))}@watch-7',
      );
      expect(banner['title'], '@watch Watch');
      expect(banner['body'], '2 new issues and 2 more ends');
      expect(
        banner['item'],
        trackerTabPath('/p', const TrackerRoutineKey('watch')),
      );
      expect(announced(), [
        {
          'project': '/p',
          'routine': 'watch',
          'ids': ['watch-7'],
          'through': 'watch-9',
        },
      ]);

      // A failure after it: a banner of its own; «nothing» says none.
      helper.publish(
        snapshotJson()
          ..['routine_tasks'] = [
            routine(
              unannounced: end('watch-10', 'failed', why: 'exit 3'),
              through: 'watch-10',
            ),
          ],
      );
      time.flushMicrotasks();
      expect(_banners(host).last['body'], 'failed: exit 3');
      expect(_banners(host), hasLength(2));
    });

    // Task 522: only a failure, only of the run whose terminal is seen, and
    // the ends waiting behind it still have their banner.
    waitingTest('a failure seen in its terminal is marked with no banner', (
      time,
      controller,
    ) {
      helper.reply('routine_announced', const <String, Object?>{});
      final asked = <String>[];
      controller.routineRunSeen = (project, routine, run) {
        asked.add('$project $routine $run');
        return run != 'watch-9';
      };
      void says(String id, String outcome) {
        helper.publish(
          snapshotJson()
            ..['routine_tasks'] = [
              routine(unannounced: end(id, outcome), others: 1, through: id),
            ],
        );
        time.flushMicrotasks();
      }

      says('watch-7', 'failed');
      says('watch-7', 'failed');
      expect(_banners(host), isEmpty);
      expect(asked, ['/p watch watch-7']);
      expect(announced(), [
        {
          'project': '/p',
          'routine': 'watch',
          'ids': ['watch-7'],
        },
      ]);

      says('watch-8', 'found');
      expect(_banners(host), hasLength(1));
      says('watch-9', 'failed');
      expect(_banners(host), hasLength(2));
    });

    waitingTest('a periodic task overdue half an hour is said, and taken '
        'back once it runs', (time, _) {
      // fixedCapturedAt is 09:00Z.
      final late = routine(next: '2026-08-24T08:40:00Z');
      helper.publish(snapshotJson()..['routine_tasks'] = [late]);
      time.flushMicrotasks();
      expect(_banners(host), isEmpty, reason: 'twenty minutes is not yet');

      final later = routine(next: '2026-08-24T08:25:00Z');
      helper.publish(snapshotJson()..['routine_tasks'] = [later]);
      time.flushMicrotasks();
      final banner = _banners(host).single;
      expect(banner['body'], startsWith('Overdue: due '));
      expect(
        banner['item'],
        trackerTabPath('/p', const TrackerRoutineKey('watch')),
      );
      helper.publish(snapshotJson()..['routine_tasks'] = [later]);
      time.flushMicrotasks();
      expect(_banners(host), hasLength(1));

      helper.publish(
        snapshotJson()
          ..['routine_tasks'] = [
            routine(next: '2026-08-24T08:25:00Z', phase: 'command'),
          ],
      );
      time.flushMicrotasks();
      expect(_withdrawn(host), [banner['id']]);
    });

    waitingTest('routines.overdue_alert: said once overdue that long', (
      time,
      _,
    ) {
      final late = routine(next: '2026-08-24T08:40:00Z');
      helper.publish(snapshotJson()..['routine_tasks'] = [late]);
      time.flushMicrotasks();
      expect(_banners(host), hasLength(1));
    }, values: WindowValues.fromJson({'routines.overdue_alert': 15})!);

    waitingTest('a run that asks what to do once the owner is back is said '
        'once per return with its answers, and taken back once it asks no '
        'more (task 152)', (time, controller) {
      Map<String, Object?> asking({bool asks = true, bool away = false}) =>
          snapshotJson()
            ..['presence'] = {'away': away}
            ..['routine_tasks'] = [
              {
                ...routine(phase: 'command'),
                'run': 'watch-12',
                'pausable': true,
                if (asks) 'asks': true,
              },
            ];
      void publish({bool asks = true, bool away = false}) {
        helper.publish(asking(asks: asks, away: away));
        time.flushMicrotasks();
      }

      publish();
      publish();
      final banner = _banners(host).single;
      expect(
        banner['id'],
        'periodic:${trackerTabPath('/p', const TrackerRoutineKey('watch'))}@back watch-12',
      );
      expect(banner['title'], "You're back, and a run is going");
      expect(banner['body'], '@watch “Watch”. Without an answer it goes on.');
      expect(
        banner['item'],
        trackerTabPath('/p', const TrackerRoutineKey('watch')),
      );
      expect(banner['buttons'], [
        {'id': 'lower', 'title': 'Lower the priority'},
        {'id': 'pause', 'title': 'Pause'},
      ]);

      // The Mac on battery for a while, or the owner's own pause let go:
      // the question is gone and back, and the owner was here all along.
      publish(asks: false);
      expect(_withdrawn(host), [banner['id']]);
      publish(asks: false);
      publish();
      expect(_banners(host), hasLength(1), reason: 'one return, one question');
      publish(asks: false);
      expect(_withdrawn(host), [banner['id']], reason: 'taken back once');

      // Away, then back once more.
      publish(asks: false, away: true);
      publish();
      expect(_banners(host), hasLength(2));

      helper.reply('routine_return_answer', const {'answer': 'pause'});
      unawaited(controller.pressBannerButton(banner['id']! as String, 'pause'));
      time.flushMicrotasks();
      final answer = helper.requests.last;
      expect(answer.type, 'routine_return_answer');
      expect(answer.payload, {
        'project': '/p',
        'routine': 'watch',
        'run': 'watch-12',
        'answer': 'pause',
      });
      publish();
      expect(_banners(host), hasLength(2), reason: 'the answer is on its way');

      // An answer that did not get through: the press took the banner away,
      // so the run asks again.
      helper.refuse('routine_return_answer', code: 'x', message: 'x');
      unawaited(controller.pressBannerButton(banner['id']! as String, 'lower'));
      time.flushMicrotasks();
      publish();
      expect(_banners(host), hasLength(3));

      // A run under the desk's queue says how long it has gone, from its
      // place (fixedCapturedAt is 09:00Z).
      publish(asks: false, away: true);
      helper.publish(
        asking()
          ..['load_desk'] = {
            'held': false,
            'places': 1,
            'share': {'cpus': 7, 'memory_mb': 16384},
            'files': true,
            'holders': [
              {
                'token': 't1',
                'place': 1,
                'cwd': '/p',
                'label': 'models.sh full',
                'command': ['models.sh', 'full'],
                'since': '2026-08-24T07:00:00Z',
                'held_since': '2026-08-24T07:48:00Z',
                'stopping': false,
                'routine': {
                  'project': '/p',
                  'key': 'watch',
                  'title': 'Watch',
                  'run': 'watch-12',
                },
              },
            ],
            'waiting': const <Object?>[],
            'outside': const <Object?>[],
          },
      );
      time.flushMicrotasks();
      expect(
        _banners(host).last['body'],
        '@watch “Watch”: running for 1 h 12 min. Without an answer it goes on.',
      );

      // No banner of this kind, or no answer of ours: nothing is asked.
      final asked = helper.requests.length;
      unawaited(controller.pressBannerButton('session-1@since', 'pause'));
      unawaited(
        controller.pressBannerButton(banner['id']! as String, 'explode'),
      );
      time.flushMicrotasks();
      expect(helper.requests, hasLength(asked));
    });

    // Task 112: a question a window before this one put up is still the
    // centre's after a restart, and goes once the run asks no more.
    waitingTest(
      'a run\'s question a window before put up is not said again, and is '
      'taken back once the run asks no more',
      (time, controller) {
        void publish({required bool asks}) {
          helper.publish(
            snapshotJson()
              ..['presence'] = {'away': false}
              ..['routine_tasks'] = [
                {
                  ...routine(phase: 'command'),
                  'run': 'watch-12',
                  'pausable': true,
                  if (asks) 'asks': true,
                },
              ],
          );
          time.flushMicrotasks();
        }

        publish(asks: true);
        expect(_banners(host), isEmpty);
        publish(asks: false);
        expect(_withdrawn(host), [
          'periodic:${trackerTabPath('/p', const TrackerRoutineKey('watch'))}@back watch-12',
        ]);
      },
      delivered: [
        'periodic:${trackerTabPath('/p', const TrackerRoutineKey('watch'))}@back watch-12',
      ],
    );

    // Task 112: a review nobody is left to run whose banner a window before
    // this one put up is no session's wait: not taken back by the waits, not
    // said a second time with its sound.
    waitingTest(
      'a stuck review a window before said out loud is not said again, and is '
      'taken back once it begins again',
      (time, controller) {
        TrackerItem item(String phase) => TrackerItem.fromJson({
          'number': 7,
          'folder': '7-task',
          'title': 'Task 7',
          'status': 'working',
          'review_run': {
            'id': 'r7',
            'stage': 'review',
            'brief': 2,
            'since': '2026-12-17T15:40:00+05:00',
            'phase': phase,
            if (phase == 'waiting')
              'out': [
                {
                  'agent': {'vendor': 'codex'},
                  'why': 'login',
                },
              ],
          },
        });
        helper.publish(snapshotJson());
        time.flushMicrotasks();
        controller.announceStuckReviews('/p', [item('waiting')]);
        time.flushMicrotasks();
        expect(_banners(host), isEmpty);
        expect(_withdrawn(host), isEmpty);
        controller.announceStuckReviews('/p', [item('reviewer')]);
        time.flushMicrotasks();
        expect(_withdrawn(host), [_stuckReview]);
      },
      delivered: [_stuckReview],
    );

    // A task whose stage's time ran out (task 72): its session works on and
    // waits for nobody, so no banner of the sessions calls the owner.
    TrackerList stopList({
      TrackerStatus status = TrackerStatus.working,
      int wait = 5,
      String? over = 'time',
    }) => TrackerList(
      project: '/p',
      exists: true,
      revision: 1,
      aliases: const {},
      notes: null,
      workflow: const TrackerWorkflowRef(
        origin: 'standard',
        cycles: (
          task: [
            TrackerStageMark(
              id: 'review',
              name: 'Review',
              limit: Duration(hours: 2),
            ),
          ],
          epic: [],
        ),
      ),
      items: [
        TrackerItem.fromJson({
          'number': 72,
          'folder': '72-limits',
          'title': 'Limits',
          'status': status.name,
          'stage': 'review',
          'wait_since': wait,
          'limits': {'stage': 'review', 'worked': 7260, 'over': ?over},
        }),
      ],
    );

    waitingTest('a stage whose time ran out is said once a wait, opens its '
        'task, and is taken back when the wait is over', (time, controller) {
      helper.publish(snapshotJson());
      time.flushMicrotasks();
      controller.announceStageStops([stopList()]);
      controller.announceStageStops([stopList()]);
      time.flushMicrotasks();
      final banner = _banners(host).single;
      expect(banner['id'], 'tracker:/p#72@5');
      expect(banner['title'], '#72 Limits');
      expect(
        banner['body'],
        'The time of stage “Review” ran out: 2 h 1 min of 2 h',
      );
      expect(banner['item'], trackerTabPath('/p', TrackerNumber(72)));

      // The owner answered: the stop is gone, and its banner with it.
      controller.announceStageStops([stopList(over: null)]);
      time.flushMicrotasks();
      expect(_withdrawn(host), ['tracker:/p#72@5']);

      // A new stop is a new wait: said again.
      controller.announceStageStops([stopList(wait: 7)]);
      time.flushMicrotasks();
      expect(_banners(host).last['id'], 'tracker:/p#72@7');
    });

    waitingTest('a stop for rounds, on review, is not said: its session ends '
        'its turn and calls; a project the window does not list keeps its '
        'banner', (time, controller) {
      helper.publish(snapshotJson());
      time.flushMicrotasks();
      controller.announceStageStops([
        stopList(status: TrackerStatus.review, over: 'rounds'),
      ]);
      controller.announceStageStops(const []);
      time.flushMicrotasks();
      expect(_banners(host), isEmpty);
      expect(_withdrawn(host), isEmpty);
    }, delivered: ['tracker:/q#3@2']);

    // The codex review of task 72, finding 9.
    waitingTest('the owner\'s Stop takes the banner back: the task waits for '
        'them on review, and is not said again', (time, controller) {
      helper.publish(snapshotJson());
      time.flushMicrotasks();
      controller.announceStageStops([stopList()]);
      time.flushMicrotasks();
      controller.announceStageStops([stopList(status: TrackerStatus.review)]);
      controller.announceStageStops([stopList(status: TrackerStatus.review)]);
      time.flushMicrotasks();
      expect(_withdrawn(host), ['tracker:/p#72@5']);
      expect(_banners(host), hasLength(1));
    });

    waitingTest('a window started after the owner\'s Stop says nothing of it', (
      time,
      controller,
    ) {
      helper.publish(snapshotJson());
      time.flushMicrotasks();
      controller.announceStageStops([stopList(status: TrackerStatus.review)]);
      time.flushMicrotasks();
      expect(_banners(host), isEmpty);
      expect(_withdrawn(host), ['tracker:/p#72@5']);
    }, delivered: ['tracker:/p#72@5']);

    // The codex review of task 72, round 2.
    waitingTest('a task let go and taken again at a stop the owner answered '
        'brings no banner back', (time, controller) {
      helper.publish(snapshotJson());
      time.flushMicrotasks();
      controller.announceStageStops([stopList()]);
      time.flushMicrotasks();
      controller.announceStageStops([stopList(status: TrackerStatus.review)]);
      time.flushMicrotasks();
      expect(_withdrawn(host), ['tracker:/p#72@5']);
      controller.announceStageStops([stopList(status: TrackerStatus.open)]);
      controller.announceStageStops([stopList(status: TrackerStatus.working)]);
      time.flushMicrotasks();
      expect(_banners(host).map((banner) => banner['id']), ['tracker:/p#72@5']);
    });

    // The codex review of task 72, round 3.
    waitingTest('a tracker made anew says its stop at a wait the old one '
        'answered', (time, controller) {
      helper.publish(snapshotJson());
      time.flushMicrotasks();
      controller.announceStageStops([stopList()]);
      time.flushMicrotasks();
      controller.announceStageStops([stopList(status: TrackerStatus.review)]);
      time.flushMicrotasks();
      expect(_withdrawn(host), ['tracker:/p#72@5']);
      // The tracker deleted and made anew: task 72 again, no stop yet.
      controller.announceStageStops([stopList(over: null)]);
      controller.announceStageStops([stopList()]);
      time.flushMicrotasks();
      expect(_banners(host).map((banner) => banner['id']), [
        'tracker:/p#72@5',
        'tracker:/p#72@5',
      ]);
    });

    // The codex review of task 72, finding 8.
    waitingTest('the banner of a project whose path holds @ stays while the '
        'window does not list the project', (time, controller) {
      helper.publish(snapshotJson());
      time.flushMicrotasks();
      controller.announceStageStops([stopList()]);
      time.flushMicrotasks();
      expect(_withdrawn(host), isEmpty);
    }, delivered: ['tracker:/project@branch#72@5']);

    waitingTest('a banner of a stop a window before this one said is not '
        'said again', (time, controller) {
      helper.publish(snapshotJson());
      time.flushMicrotasks();
      controller.announceStageStops([stopList()]);
      time.flushMicrotasks();
      expect(_banners(host), isEmpty);
      // Nor taken back by the sessions' banners.
      helper.publish(snapshotJson());
      time.flushMicrotasks();
      expect(_withdrawn(host), isEmpty);
    }, delivered: ['tracker:/p#72@5']);

    waitingTest('a window that does not speak to the host says nothing', (
      time,
      controller,
    ) {
      helper.publish(snapshotJson());
      time.flushMicrotasks();
      controller.announceStageStops([stopList()]);
      time.flushMicrotasks();
      expect(_banners(host), isEmpty);
    }, speaksToHost: false);

    final ineligible = <String, Map<String, Object?>>{
      'work resumes': snapshotJson(agents: [agentSessionJson(id: 'session-1')]),
      'seen': snapshotJson(agents: [waiting(attention: 'seen')]),
      'muted': snapshotJson(
        agents: [waiting()],
        settings: settingsJson(mutedSessions: ['session-1']),
      ),
      'departed': snapshotJson(agents: []),
      'program-owned': snapshotJson(agents: [waiting(startedBy: 'program')]),
    };
    for (final entry in ineligible.entries) {
      waitingTest('does not notify when ${entry.key}', (time, _) {
        helper.publish(entry.value);
        time.flushMicrotasks();
        expect(_banners(host), isEmpty);
        expect(_withdrawn(host), isEmpty);
      });
    }

    waitingTest('a newly confirmed episode gets its own immediate banner', (
      time,
      _,
    ) {
      helper.publish(snapshotJson(agents: [waiting()]));
      time.flushMicrotasks();
      helper.publish(
        snapshotJson(agents: [waiting(since: '2026-08-24T08:45:00.000Z')]),
      );
      time.flushMicrotasks();
      expect(_banners(host), hasLength(2));
      expect(_banners(host).last['id'], 'session-1@2026-08-24T08:45:00.000Z');
    });

    waitingTest(
      'independent sessions are announced once with their own terminals',
      (time, _) {
        helper.publish(snapshotJson(agents: [waiting(tty: 'ttys041')]));
        time.flushMicrotasks();
        helper.publish(
          snapshotJson(
            agents: [
              waiting(tty: 'ttys042'),
              waiting(id: 'session-2'),
            ],
          ),
        );
        time.flushMicrotasks();
        expect(_banners(host).map((banner) => banner['tty']), [
          'ttys041',
          null,
        ]);
      },
    );

    // Where a press on the row goes: a job no terminal shows opens in the
    // app's console, and one a terminal shows goes to that terminal. Without
    // the job the press opened the dashboard, and on 2026-10-16 the owner said
    // «нажатие уведомления открыло окно, а не консоль». A job of Saqlume's
    // that another terminal watches opens in the app's console, as a press on
    // its row does since 2026-10-20.
    waitingTest('a banner carries the job only when no terminal shows it', (
      time,
      controller,
    ) {
      controller.reportConsoleTerminals(['ttys020']);
      helper.publish(
        snapshotJson(
          agents: [
            waiting(jobId: '19826431'),
            waiting(id: 'session-2', tty: 'ttys041', jobId: '99021a86'),
            waiting(id: 'session-3'),
            waiting(
              id: 'session-4',
              tty: 'ttys042',
              jobId: '5a1e0c22',
              own: true,
            ),
          ],
        ),
      );
      time.flushMicrotasks();
      expect(_banners(host).map((banner) => (banner['tty'], banner['job'])), [
        (null, '19826431'),
        ('ttys041', null),
        (null, null),
        (null, '5a1e0c22'),
      ]);
    });

    // A codex thread no window shows has neither a terminal nor a job: its
    // row rides with the banner, and the window does what a press on it
    // does. A window that names its thread goes to its terminal.
    waitingTest('a banner carries the row of a codex thread no window shows', (
      time,
      controller,
    ) {
      helper.publish(
        snapshotJson(
          agents: [
            waiting(
              id: 'process-codex-502-0-1',
              pid: null,
              threadId: '01a163dc-9f7e-7c63-b187-b82275ddc239',
            ),
            waiting(
              id: 'session-2',
              tty: 'ttys041',
              threadId: '01a163dc-9f7e-7c63-b187-b82275ddc239',
            ),
          ],
        ),
      );
      time.flushMicrotasks();
      expect(
        _banners(host)
            .map((banner) => (banner['tty'], banner['job'], banner['session'])),
        [(null, null, 'process-codex-502-0-1'), ('ttys041', null, null)],
      );
    });

    // An own conversation another program's terminal shows goes on in a
    // terminal of the window, as a press on its row does: the row rides
    // with the banner, and the terminal is not raised. One the window's own
    // terminal shows goes to it.
    waitingTest('a banner carries the row of an own codex window in another '
        'terminal', (time, controller) {
      controller.reportWindowTerminals({'t00000001': 'ttys004'});
      helper.publish(
        snapshotJson(
          agents: [
            waiting(
              id: 'session-1',
              tty: 'ttys041',
              own: true,
              threadId: '01a163dc-9f7e-7c63-b187-b82275ddc239',
            ),
            waiting(
              id: 'session-2',
              tty: 'ttys004',
              own: true,
              threadId: '01a163dc-9f7e-7c63-b187-b82275ddc239',
            ),
          ],
        ),
      );
      time.flushMicrotasks();
      expect(
        _banners(host)
            .map((banner) => (banner['tty'], banner['job'], banner['session'])),
        [(null, null, 'session-1'), ('ttys004', null, null)],
      );
    });

    waitingTest('a refused banner can retry on the next confirmed snapshot', (
      time,
      _,
    ) {
      host.fail('postNotification', PlatformException(code: 'unavailable'));
      helper.publish(snapshotJson(agents: [waiting()]));
      time.flushMicrotasks();
      expect(_banners(host), hasLength(1));
      host.worksAgain('postNotification');
      helper.publish(snapshotJson(agents: [waiting()]));
      time.flushMicrotasks();
      expect(_banners(host), hasLength(2));
    });

    /// The owner's question in TODO.md, 2026-11-13: «можем удалять системные
    /// уведомления об ожидании, когда я зашёл в сессию или когда ожидание
    /// ушло?» Within one window they went; a banner a window before a restart
    /// had posted stayed for hours, since the set of episodes told about lived
    /// in that window alone. The window asks the centre what it holds first.
    waitingTest(
      'a banner a window before a restart left is taken back with its wait',
      (time, _) {
        helper.publish(snapshotJson(agents: [waiting()]));
        time.flushMicrotasks();
        expect(_withdrawn(host), ['session-9@2026-08-24T07:00:00.000Z']);
        expect(
          _banners(host),
          isEmpty,
          reason: 'a wait still on is told about once, not again per launch',
        );
        helper.publish(snapshotJson(agents: [waiting(attention: 'seen')]));
        time.flushMicrotasks();
        expect(_withdrawn(host), [
          'session-9@2026-08-24T07:00:00.000Z',
          'session-1@2026-08-24T08:30:00.000Z',
        ]);
      },
      delivered: [
        'session-1@2026-08-24T08:30:00.000Z',
        'session-9@2026-08-24T07:00:00.000Z',
      ],
    );

    waitingTest(
      'a notification centre that does not answer holds the window two seconds',
      (time, _) {
        time.elapse(const Duration(milliseconds: 1900));
        expect(helper.connectCount, 0, reason: 'still asking the centre');
        time.elapse(const Duration(milliseconds: 100));
        expect(helper.connectCount, 1);
        helper.publish(snapshotJson(agents: [waiting()]));
        time.flushMicrotasks();
        expect(_banners(host), hasLength(1));
        host.letGo('deliveredNotifications');
      },
      deliveredSilent: true,
    );

    waitingTest('shown banners are withdrawn on seen or resumed episodes', (
      time,
      _,
    ) {
      helper.publish(snapshotJson(agents: [waiting()]));
      time.flushMicrotasks();
      helper.publish(snapshotJson(agents: [waiting(attention: 'seen')]));
      time.flushMicrotasks();
      helper.publish(snapshotJson(agents: [waiting(attention: 'seen')]));
      time.flushMicrotasks();
      expect(_withdrawn(host), ['session-1@2026-08-24T08:30:00.000Z']);
      helper.publish(
        snapshotJson(agents: [waiting(since: '2026-08-24T08:45:00.000Z')]),
      );
      time.flushMicrotasks();
      helper.publish(snapshotJson(agents: [agentSessionJson(id: 'session-1')]));
      time.flushMicrotasks();
      expect(_withdrawn(host), [
        'session-1@2026-08-24T08:30:00.000Z',
        'session-1@2026-08-24T08:45:00.000Z',
      ]);
      expect(_banners(host), hasLength(2));
    });

    // A job holding a session is the third episode. Its banner waits for the
    // helper's word that the job has held long enough, and comes only while
    // the row still calls: one rule for the row, the status bar and the
    // banner, the owner's word of 2026-10-28 — once he has seen it, it calls
    // no more.
    Map<String, Object?> held({
      String id = 'session-1',
      String heldSince = '2026-08-24T08:30:00.000Z',
      bool calling = true,
      String? attention = 'unseen',
      String? startedBy,
    }) => agentSessionJson(
      id: id,
      name: 'kj',
      state: 'backgroundJob',
      backgroundSince: '2026-08-24T08:29:00.000Z',
      jobHeldSince: heldSince,
      jobAsksOutLoud: calling,
      attention: attention,
      startedBy: startedBy,
    );

    waitingTest('a job that has held long enough calls with its own words', (
      time,
      _,
    ) {
      helper.publish(snapshotJson(agents: [held()]));
      time.flushMicrotasks();
      final banners = _banners(host);
      expect(banners, hasLength(1));
      expect(banners.single['title'], 'kj');
      expect(
        banners.single['body'],
        'a background job has held this session for 30 min',
      );
      expect(banners.single['id'], 'session-1@2026-08-24T08:30:00.000Z');
    });

    waitingTest('a job still inside the patience calls for nothing', (time, _) {
      helper.publish(snapshotJson(agents: [held(calling: false)]));
      time.flushMicrotasks();
      expect(_banners(host), isEmpty);
    });

    waitingTest('a job the owner has seen calls no more', (time, _) {
      helper.publish(snapshotJson(agents: [held(attention: 'seen')]));
      time.flushMicrotasks();
      expect(_banners(host), isEmpty);
    });

    waitingTest('seeing a job takes its banner back', (time, _) {
      helper.publish(snapshotJson(agents: [held()]));
      time.flushMicrotasks();
      expect(_banners(host), hasLength(1));
      helper.publish(snapshotJson(agents: [held(attention: 'seen')]));
      time.flushMicrotasks();
      expect(_withdrawn(host), ['session-1@2026-08-24T08:30:00.000Z']);
      expect(_banners(host), hasLength(1));
    });

    /// The owner's word of 2026-10-30: «сразу делать то, что ожидаем. и
    /// только потом подтверждать (или отвергать)».
    waitingTest('«Seen» takes the banner back at the press', (
      time,
      controller,
    ) {
      helper.reply('acknowledge_session', {});
      helper.hold('acknowledge_session');
      helper.publish(snapshotJson(agents: [held()]));
      time.flushMicrotasks();
      expect(_banners(host), hasLength(1));

      unawaited(controller.acknowledgeSession('session-1'));
      time.flushMicrotasks();
      expect(_withdrawn(host), ['session-1@2026-08-24T08:30:00.000Z']);
      // A snapshot the helper made before the press says nothing new.
      helper.publish(snapshotJson(agents: [held()]));
      time.flushMicrotasks();
      expect(_banners(host), hasLength(1));
      helper.letGo('acknowledge_session');
      time.flushMicrotasks();
    });

    waitingTest('«Stop tracking» takes the banner back at the press', (
      time,
      controller,
    ) {
      helper.reply('set_session_tracking', {});
      helper.hold('set_session_tracking');
      helper.publish(snapshotJson(agents: [held()]));
      time.flushMicrotasks();

      unawaited(controller.setSessionTracking('session-1', muted: true));
      time.flushMicrotasks();
      expect(_withdrawn(host), ['session-1@2026-08-24T08:30:00.000Z']);
      helper.letGo('set_session_tracking');
      time.flushMicrotasks();
    });

    waitingTest('a refused «Seen» calls again', (time, controller) {
      helper.refuse(
        'acknowledge_session',
        code: 'invalid_request',
        message: 'No session by that id.',
      );
      helper.hold('acknowledge_session');
      helper.publish(snapshotJson(agents: [held()]));
      time.flushMicrotasks();

      unawaited(controller.acknowledgeSession('session-1'));
      time.flushMicrotasks();
      expect(_withdrawn(host), hasLength(1));
      helper.letGo('acknowledge_session');
      time.flushMicrotasks();
      expect(_banners(host), hasLength(2));
    });

    // The owner met the two apart on 2026-10-28: the menu bar item, gone since
    // task 96, rang for a job three hours old while its row, quieted by his
    // visit, said nothing.
    waitingTest('the status bar calls exactly while the row does', (
      time,
      controller,
    ) {
      String robot() => controller.statusAgents.name;

      helper.publish(snapshotJson(agents: [held(calling: false)]));
      time.flushMicrotasks();
      expect(robot(), 'calling', reason: 'the row asks before the banner');
      helper.publish(snapshotJson(agents: [held(attention: 'seen')]));
      time.flushMicrotasks();
      expect(robot(), 'working', reason: 'seen, however old the job');
      helper.publish(
        snapshotJson(agents: [held(calling: false, attention: null)]),
      );
      time.flushMicrotasks();
      expect(robot(), 'working', reason: 'a young job asks for nothing');
    });

    waitingTest('a job a program left behind calls nobody', (time, _) {
      helper.publish(snapshotJson(agents: [held(startedBy: 'program')]));
      time.flushMicrotasks();
      expect(_banners(host), isEmpty);
    });

    waitingTest('the call is taken back when the job lets the session go', (
      time,
      _,
    ) {
      helper.publish(snapshotJson(agents: [held()]));
      time.flushMicrotasks();
      helper.publish(snapshotJson(agents: [agentSessionJson(id: 'session-1')]));
      time.flushMicrotasks();
      expect(_withdrawn(host), ['session-1@2026-08-24T08:30:00.000Z']);
    });

    // A question codex asked while its turn goes on is the fourth episode
    // (task 403): its banner says the question, the owner's pick of the
    // words, and the row works on.
    Map<String, Object?> asking({
      String since = '2026-08-24T08:50:00.000Z',
      String text = 'Какой вид взять?',
      String? attention = 'unseen',
      String? startedBy,
      String state = 'working',
    }) => agentSessionJson(
      id: 'session-1',
      name: 'codex-a',
      vendor: 'codex',
      state: state,
      askedMidTurnSince: since,
      askedMidTurnText: text,
      attention: attention,
      startedBy: startedBy,
    );

    waitingTest('a codex question mid-turn calls with its words', (time, _) {
      helper.publish(snapshotJson(agents: [asking()]));
      time.flushMicrotasks();
      final banners = _banners(host);
      expect(banners, hasLength(1));
      expect(banners.single['title'], 'codex-a');
      expect(banners.single['body'], 'asks: Какой вид взять?');
      expect(banners.single['id'], 'session-1@2026-08-24T08:50:00.000Z');
    });

    // Claude Code ended its turn on a question with a subagent out (task
    // 434): the same episode, and the same banner.
    Map<String, Object?> claudeAsking({String? text = 'Какой ответ взять?'}) =>
        agentSessionJson(
          id: 'session-1',
          name: 'saqlume#422',
          vendor: 'claude',
          state: 'runningSubagents',
          askedMidTurnSince: '2026-08-24T08:50:00.000Z',
          askedMidTurnText: text,
          attention: 'unseen',
        );

    waitingTest('a question at the turn\'s end with work out calls with its '
        'words, and one with none as a wait does', (time, _) {
      helper.publish(snapshotJson(agents: [claudeAsking()]));
      time.flushMicrotasks();
      expect(_banners(host).single['body'], 'asks: Какой ответ взять?');
      expect(_banners(host).single['id'], 'session-1@2026-08-24T08:50:00.000Z');
      helper.publish(
        snapshotJson(agents: [claudeAsking(text: null)..['id'] = 'session-2']),
      );
      time.flushMicrotasks();
      expect(_banners(host).last['body'], 'waits for you');
    });

    waitingTest('the work gone, the wait the question began rings nothing '
        'new', (time, _) {
      helper.publish(snapshotJson(agents: [claudeAsking()]));
      time.flushMicrotasks();
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'session-1',
              name: 'saqlume#422',
              vendor: 'claude',
              state: 'waitingInput',
              waitingSince: '2026-08-24T08:50:00.000Z',
              attention: 'unseen',
            ),
          ],
        ),
      );
      time.flushMicrotasks();
      expect(_banners(host), hasLength(1), reason: 'the same episode');
      expect(_withdrawn(host), isEmpty);
    });

    // The session says itself what it waits for (task 529).
    Map<String, Object?> saying(
      String whom, {
      String state = 'waitingInput',
      String? what = 'Сборка',
      String? attention,
      String since = '2026-08-24T08:50:00.000Z',
      bool overdue = false,
      bool carried = false,
    }) => agentSessionJson(
      id: 'session-1',
      name: 'server',
      vendor: 'claude',
      state: state,
      waitingSince: state == 'waitingInput' ? since : null,
      askedMidTurnSince: whom == 'owner' && state == 'backgroundJob'
          ? since
          : null,
      askedMidTurnText: whom == 'owner' && state == 'backgroundJob'
          ? what
          : null,
      attention: attention,
      waiting: {
        'for': whom,
        'since': since,
        if (!carried) 'what': what,
        if (overdue) 'until': '2026-08-24T08:55:00.000Z',
        if (overdue) 'overdue': true,
        if (carried) 'carried': true,
      },
    );

    waitingTest('a session waiting for its own is at work and calls nobody '
        'till its limit has passed, then once', (time, controller) {
      void publish(Map<String, Object?> row) {
        helper.publish(snapshotJson(agents: [row]));
        time.flushMicrotasks();
      }

      for (final state in ['waitingInput', 'backgroundJob']) {
        publish(saying('own', state: state));
        expect(controller.statusAgents.name, 'working', reason: state);
      }
      expect(_banners(host), isEmpty);

      publish(
        saying(
          'own',
          state: 'waitingInput',
          attention: 'unseen',
          overdue: true,
        ),
      );
      expect(controller.statusAgents.name, 'calling');
      expect(controller.statusAgentsSession, 'session-1');
      expect(
        _banners(host).single['body'],
        'waits longer than it meant to: Сборка',
      );
      expect(_banners(host).single['id'], 'session-1@2026-08-24T08:50:00.000Z');
      publish(
        saying(
          'own',
          state: 'backgroundJob',
          attention: 'unseen',
          overdue: true,
        ),
      );
      expect(_banners(host), hasLength(1), reason: 'the same wait');

      helper.reply('acknowledge_session', {});
      unawaited(controller.acknowledgeSession('session-1'));
      time.flushMicrotasks();
      expect(
        helper.requests
            .lastWhere((sent) => sent.type == 'acknowledge_session')
            .payload,
        {'session_id': 'session-1', 'since': '2026-08-24T08:50:00.000Z'},
      );
      expect(_withdrawn(host), ['session-1@2026-08-24T08:50:00.000Z']);
      expect(controller.statusAgents.name, 'working');
    });

    waitingTest('a wait for the owner calls once with its words, over the '
        'turns the owner did not start and the work under it', (time, _) {
      void publish(Map<String, Object?> row) {
        helper.publish(snapshotJson(agents: [row]));
        time.flushMicrotasks();
      }

      publish(saying('owner', state: 'backgroundJob', attention: 'unseen'));
      expect(_banners(host).single['body'], 'asks: Сборка');
      for (var turn = 0; turn < 2; turn++) {
        publish(saying('owner', state: 'working', carried: true));
        publish(saying('owner', attention: 'unseen'));
      }
      expect(_banners(host), hasLength(1));
      expect(_withdrawn(host), isEmpty);

      // The turn spoke, and the word is gone: so is the banner.
      publish(saying('owner', state: 'working', carried: true));
      publish(agentSessionJson(id: 'session-1', name: 'server'));
      expect(_withdrawn(host), ['session-1@2026-08-24T08:50:00.000Z']);

      // With no work under it, the words are the banner's all the same.
      publish(
        saying('owner', attention: 'unseen', since: '2026-08-24T08:58:00.000Z'),
      );
      expect(_banners(host), hasLength(2));
      expect(_banners(host).last['body'], 'asks: Сборка');
      expect(_banners(host).last['quiet'], isNot(isTrue));
    });

    waitingTest(
      'a window started in the middle of a carried turn keeps the banner of '
      'the one before and rings no second time',
      (time, _) {
        for (final row in [
          saying('owner', state: 'working', carried: true),
          saying('owner', attention: 'unseen'),
        ]) {
          helper.publish(snapshotJson(agents: [row]));
          time.flushMicrotasks();
        }
        expect(_withdrawn(host), isEmpty);
        expect(
          _banners(host).where((banner) => banner['quiet'] != true),
          isEmpty,
        );
      },
      delivered: ['session-1@2026-08-24T08:50:00.000Z'],
    );

    waitingTest('a second question under the call says its words quietly', (
      time,
      _,
    ) {
      helper.publish(snapshotJson(agents: [asking()]));
      time.flushMicrotasks();
      helper.publish(snapshotJson(agents: [asking()]));
      time.flushMicrotasks();
      expect(_banners(host), hasLength(1), reason: 'nothing new is said');
      helper.publish(snapshotJson(agents: [asking(text: 'Куда класть?')]));
      time.flushMicrotasks();
      final banners = _banners(host);
      expect(banners, hasLength(2));
      expect(banners.last['body'], 'asks: Куда класть?');
      expect(banners.last['id'], 'session-1@2026-08-24T08:50:00.000Z');
      expect(banners.last['quiet'], isTrue);
    });

    waitingTest('the question seen or the turn ended takes its banner back', (
      time,
      _,
    ) {
      helper.publish(snapshotJson(agents: [asking()]));
      time.flushMicrotasks();
      helper.publish(snapshotJson(agents: [asking(attention: 'seen')]));
      time.flushMicrotasks();
      expect(_withdrawn(host), ['session-1@2026-08-24T08:50:00.000Z']);
      helper.publish(
        snapshotJson(agents: [asking(since: '2026-08-24T08:55:00.000Z')]),
      );
      time.flushMicrotasks();
      expect(_banners(host), hasLength(2), reason: 'a new question calls');
      // The turn ends: the wait calls with its own words.
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'session-1',
              name: 'codex-a',
              vendor: 'codex',
              state: 'waitingInput',
              waitingSince: '2026-08-24T08:58:00.000Z',
              attention: 'unseen',
            ),
          ],
        ),
      );
      time.flushMicrotasks();
      expect(_withdrawn(host).last, 'session-1@2026-08-24T08:55:00.000Z');
      expect(_banners(host).last['body'], 'waits for you');
    });

    waitingTest('a question a program asked, or a muted one, calls nobody', (
      time,
      controller,
    ) {
      helper.publish(snapshotJson(agents: [asking(startedBy: 'program')]));
      time.flushMicrotasks();
      expect(_banners(host), isEmpty);
      expect(controller.statusAgents.name, isNot('calling'));
    });

    waitingTest('«Seen» names the question it saw, and a new one calls', (
      time,
      controller,
    ) {
      helper.reply('acknowledge_session', {});
      helper.hold('acknowledge_session');
      helper.publish(snapshotJson(agents: [asking()]));
      time.flushMicrotasks();
      expect(controller.statusAgents.name, 'calling');
      expect(controller.statusAgentsSession, 'session-1');

      unawaited(controller.acknowledgeSession('session-1'));
      time.flushMicrotasks();
      expect(
        helper.requests
            .lastWhere((request) => request.type == 'acknowledge_session')
            .payload,
        {'session_id': 'session-1', 'since': '2026-08-24T08:50:00.000Z'},
      );
      expect(_withdrawn(host), ['session-1@2026-08-24T08:50:00.000Z']);
      expect(controller.statusAgents.name, 'working');
      // The helper's snapshot made before the press says nothing new; the
      // next question, after the one he saw, calls at once.
      helper.publish(snapshotJson(agents: [asking()]));
      time.flushMicrotasks();
      expect(_banners(host), hasLength(1));
      helper.publish(
        snapshotJson(agents: [asking(since: '2026-08-24T08:55:00.000Z')]),
      );
      time.flushMicrotasks();
      expect(_banners(host), hasLength(2));
      expect(controller.statusAgents.name, 'calling');
      helper.letGo('acknowledge_session');
      time.flushMicrotasks();
    });

    test('reconnection announces waiting only from a fresh snapshot', () async {
      final time = FakeAsync();
      final controller = time.run((_) {
        final controller = AppController(
          client: HelperClient(
            transport: helper,
            delay: helper.waitBeforeReconnect,
          ),
          clock: () => DateTime.parse(fixedCapturedAt),
        );
        controller.start();
        return controller;
      });
      Future<void> settleConnection() async {
        // Transport closure crosses between the fake timer zone and the real
        // stream lifecycle in several asynchronous steps.
        for (var turn = 0; turn < 5; turn += 1) {
          time.flushMicrotasks();
          await pumpEventQueue();
        }
      }

      await settleConnection();
      try {
        helper.publish(
          snapshotJson(agents: [agentSessionJson(id: 'session-1')]),
        );
        time.flushMicrotasks();
        final disconnected = helper.breakConnection();
        await settleConnection();
        await disconnected;
        time.flushMicrotasks();
        expect(controller.isConnected, isFalse);
        expect(_banners(host), isEmpty);
        helper.acceptsConnections = true;
        helper.allowReconnect();
        await settleConnection();
        time.flushMicrotasks();
        expect(controller.isConnected, isTrue);
        expect(_banners(host), isEmpty);
        helper.publish(snapshotJson(agents: [waiting()]));
        await settleConnection();
        time.flushMicrotasks();
        await settleConnection();
        expect(_banners(host), hasLength(1));
      } finally {
        controller.dispose();
        time.flushMicrotasks();
      }
    });

    waitingTest('a closed controller cannot announce new snapshots', (
      time,
      controller,
    ) {
      controller.close();
      helper.publish(
        snapshotJson(
          agents: [
            waiting(),
            waiting(id: 'session-2'),
          ],
        ),
      );
      time.flushMicrotasks();
      time.flushMicrotasks();
      expect(_banners(host), isEmpty);
    });

    waitingTest('only the engine that speaks to the host asks for one', (
      time,
      _,
    ) {
      helper.publish(snapshotJson(agents: [waiting()]));
      time.flushMicrotasks();
      expect(_banners(host), isEmpty);
    }, speaksToHost: false);
  });

  group('the owner\'s hand on a waiting session', () {
    test('seeing a session names it to the helper', () async {
      helper.reply('acknowledge_session', {'changed': true});
      final controller = await connected();

      await controller.acknowledgeSession('session-1');

      final request = helper.requests.lastWhere(
        (request) => request.type == 'acknowledge_session',
      );
      expect(request.payload, {'session_id': 'session-1'});
    });

    test('muting and unmuting name the session and the direction', () async {
      helper.reply('set_session_tracking', {});
      final controller = await connected();

      await controller.setSessionTracking('session-1', muted: true);
      await controller.setSessionTracking('session-1', muted: false);

      final payloads = helper.requests
          .where((request) => request.type == 'set_session_tracking')
          .map((request) => request.payload)
          .toList();
      expect(payloads, [
        {'session_id': 'session-1', 'muted': true},
        {'session_id': 'session-1', 'muted': false},
      ]);
    });

    /// The owner's word of 2026-10-30: «сразу делать то, что ожидаем. и только
    /// потом подтверждать (или отвергать)». The row used to keep its cup until
    /// the helper's next snapshot.
    test('a silence stands at once, until the helper says it', () async {
      final controller = await connected();
      Map<String, Object?> rows({List<String> muted = const []}) =>
          snapshotJson(
            agents: [agentSessionJson(id: 's1')],
            settings: settingsJson(mutedSessions: muted),
          );
      helper.publish(rows());
      await pumpEventQueue();
      var told = 0;
      controller.addListener(() => told++);
      helper.hold('set_session_tracking');

      final silence = controller.setSessionTracking('s1', muted: true);

      expect(controller.settings.mutedSessions, contains('s1'));
      expect(controller.settings.mutedSince['s1'], isNotNull);
      expect(told, greaterThan(0), reason: 'the screen is told at once');

      // A snapshot the helper made before the press says the old word.
      helper.publish(rows());
      await pumpEventQueue();
      expect(controller.settings.mutedSessions, contains('s1'));

      helper.letGo('set_session_tracking');
      await silence;
      helper.publish(rows(muted: ['s1']));
      await pumpEventQueue();
      expect(controller.settings.mutedSessions, ['s1']);

      // Once it agrees, the helper's word is the word again.
      helper.publish(rows());
      await pumpEventQueue();
      expect(controller.settings.mutedSessions, isEmpty);
    });

    test('watching again shows at once too', () async {
      final controller = await connected();
      helper.publish(
        snapshotJson(
          agents: [agentSessionJson(id: 's1')],
          settings: settingsJson(mutedSessions: ['s1']),
        ),
      );
      await pumpEventQueue();
      helper.hold('set_session_tracking');

      final watch = controller.setSessionTracking('s1', muted: false);

      expect(controller.settings.mutedSessions, isEmpty);
      helper.letGo('set_session_tracking');
      await watch;
    });

    test('a silence the helper refuses goes back to its word', () async {
      final controller = await connected();
      helper.publish(snapshotJson(agents: [agentSessionJson(id: 's1')]));
      await pumpEventQueue();
      helper.refuse(
        'set_session_tracking',
        code: 'request_failed',
        message: 'The helper request could not be completed',
      );

      final silence = controller.setSessionTracking('s1', muted: true);
      expect(controller.settings.mutedSessions, contains('s1'));

      await silence;
      expect(controller.settings.mutedSessions, isEmpty);
      expect(controller.operationError, isNotNull);
    });

    group('a confirmed stop counts at once', () {
      String robot(AppController controller) => controller.statusAgents.name;
      Map<String, Object?> working({String? jobId}) => agentSessionJson(
        id: 's1',
        state: 'working',
        jobId: jobId,
        name: 'kj',
      );

      test('a job\'s row stands unloaded until the process is gone', () async {
        final controller = await connected();
        helper.publish(snapshotJson(agents: [working(jobId: 'bb0b8993')]));
        await pumpEventQueue();
        expect(robot(controller), 'working');

        controller.showStopped('s1');
        await pumpEventQueue();

        final row = controller.agentRows.single;
        expect(row.id, 's1');
        expect(row.state, AgentSessionState.unloaded);
        expect(row.jobId, 'bb0b8993');
        expect(row.name, 'kj');
        expect(
          robot(controller),
          'none',
          reason: 'the robot stops working at once',
        );

        // A snapshot the helper made before the process went still has it.
        helper.publish(snapshotJson(agents: [working(jobId: 'bb0b8993')]));
        await pumpEventQueue();
        expect(controller.agentRows.single.state, AgentSessionState.unloaded);

        // The helper keeps the process a cycle longer beside the job it
        // already sends unloaded: one row, the helper's.
        helper.publish(
          snapshotJson(
            agents: [working(jobId: 'bb0b8993')],
            unloadedSessions: [unloadedSessionJson()],
          ),
        );
        await pumpEventQueue();
        expect(controller.agentRows.map((row) => row.id), [
          'job-claude-501-bb0b8993',
        ]);

        // Gone: the helper's word is the word again, and a session that
        // comes back under the same id is at work.
        helper.publish(snapshotJson(unloadedSessions: [unloadedSessionJson()]));
        await pumpEventQueue();
        helper.publish(snapshotJson(agents: [working(jobId: 'bb0b8993')]));
        await pumpEventQueue();
        expect(controller.agentRows.single.state, AgentSessionState.working);
      });

      test('a row with no conversation goes at once', () async {
        final controller = await connected();
        helper.publish(snapshotJson(agents: [working()]));
        await pumpEventQueue();

        controller.showStopped('s1');

        expect(controller.agentRows, isEmpty);
      });

      test('a stop that did not go clean brings the row back', () async {
        final controller = await connected();
        helper.publish(snapshotJson(agents: [working()]));
        await pumpEventQueue();
        expect(robot(controller), 'working');

        controller.showStopped('s1');
        controller.forgetStopped('s1');
        await pumpEventQueue();

        expect(controller.agentRows.single.state, AgentSessionState.working);
        expect(robot(controller), 'working');
      });
    });

    group('a row made own wears the mark at once', () {
      Map<String, Object?> foreign({bool own = false}) => snapshotJson(
        agents: [agentSessionJson(id: 's1', jobId: '975e0f1b', own: own)],
      );
      bool? ownOf(AppController controller, String id) =>
          controller.agentRows.singleWhere((row) => row.id == id).own;

      test('the press marks the row until the helper says it', () async {
        final controller = await connected();
        helper.publish(foreign());
        await pumpEventQueue();
        helper.reply('set_session_own', {});
        helper.hold('set_session_own');

        final marked = controller.setSessionOwn(
          sessionId: 's1',
          row: 's1',
          own: true,
        );

        expect(ownOf(controller, 's1'), isTrue);
        // A snapshot the helper made before the press says the old word.
        helper.publish(foreign());
        await pumpEventQueue();
        expect(ownOf(controller, 's1'), isTrue);

        helper.letGo('set_session_own');
        expect(await marked, isTrue);
        helper.publish(foreign(own: true));
        await pumpEventQueue();
        expect(ownOf(controller, 's1'), isTrue);

        // Once it agrees, the helper's word is the word again.
        helper.publish(foreign());
        await pumpEventQueue();
        expect(ownOf(controller, 's1'), isFalse);
      });

      test('an unloaded row marked by its job wears it too', () async {
        final controller = await connected();
        helper.publish(
          snapshotJson(
            unloadedSessions: [
              unloadedSessionJson(jobId: '975e0f1b', own: false),
            ],
          ),
        );
        await pumpEventQueue();
        final row = controller.agentRows.single;
        helper.reply('set_session_own', {});
        helper.hold('set_session_own');

        unawaited(
          controller.setSessionOwn(jobId: '975e0f1b', row: row.id, own: true),
        );

        expect(controller.agentRows.single.own, isTrue);
        expect(controller.agentRows.single.unloaded?.own, isTrue);
        helper.letGo('set_session_own');
      });

      test('a refused mark comes off the row', () async {
        final controller = await connected();
        helper.publish(foreign());
        await pumpEventQueue();
        helper.refuse(
          'set_session_own',
          code: 'no_such_session',
          message: 'No session by that id.',
        );
        helper.hold('set_session_own');

        final marked = controller.setSessionOwn(
          sessionId: 's1',
          row: 's1',
          own: true,
        );
        expect(ownOf(controller, 's1'), isTrue);

        helper.letGo('set_session_own');
        expect(await marked, isFalse);
        expect(ownOf(controller, 's1'), isFalse);
        expect(controller.operationError, isNotNull);
      });

      test('a mark asked with no row waits for the helper', () async {
        final controller = await connected();
        helper.publish(foreign());
        await pumpEventQueue();
        helper.reply('set_session_own', {});
        helper.hold('set_session_own');

        unawaited(controller.setSessionOwn(sessionId: 's1', own: true));

        expect(ownOf(controller, 's1'), isFalse);
        helper.letGo('set_session_own');
      });
    });

    group('a section and an order count at once', () {
      Map<String, Object?> placed({
        Map<String, String> sections = const {},
        List<String> order = const [],
      }) => snapshotJson(
        agents: [
          agentSessionJson(id: 'a'),
          agentSessionJson(id: 'b'),
        ],
        settings: settingsJson(sessionSections: sections, sectionOrder: order),
      );

      test('a session moves at the press, until the helper says it', () async {
        final controller = await connected();
        helper.publish(placed(sections: {'b': 's2'}));
        await pumpEventQueue();
        helper.reply('set_session_section', {});
        helper.hold('set_session_section');

        final moving = controller.setSessionSection('a', 's1');
        final leaving = controller.setSessionSection('b', null);

        expect(controller.settings.sessionSections, {'a': 's1'});
        // A snapshot the helper made before the press says the old word.
        helper.publish(placed(sections: {'b': 's2'}));
        await pumpEventQueue();
        expect(controller.settings.sessionSections, {'a': 's1'});

        helper.letGo('set_session_section');
        expect(await moving, isTrue);
        expect(await leaving, isTrue);
        // The first snapshot after the answer is the helper's word.
        helper.publish(placed(sections: {'a': 's2'}));
        await pumpEventQueue();
        expect(controller.settings.sessionSections, {'a': 's2'});
      });

      test(
        'an order stands at the press, each laid on the one before',
        () async {
          final controller = await connected();
          helper.publish(placed(order: ['x', 'p', 'q', 'r', 'y']));
          await pumpEventQueue();
          helper.reply('set_section_order', {});
          helper.hold('set_section_order');

          unawaited(controller.setSectionOrder(['r', 'p', 'q']));
          expect(controller.settings.sectionOrder, ['x', 'r', 'p', 'q', 'y']);
          unawaited(controller.setSectionOrder(['q', 'r', 'p', 'z']));
          expect(controller.settings.sectionOrder, [
            'x',
            'q',
            'r',
            'p',
            'z',
            'y',
          ]);

          // The helper has written the first and not the second: the second
          // still stands on it.
          helper.publish(placed(order: ['x', 'r', 'p', 'q', 'y']));
          await pumpEventQueue();
          expect(controller.settings.sectionOrder, [
            'x',
            'q',
            'r',
            'p',
            'z',
            'y',
          ]);
          helper.letGo('set_section_order');
        },
      );

      test('a refused move goes back', () async {
        final controller = await connected();
        helper.publish(placed());
        await pumpEventQueue();
        helper.refuse(
          'set_session_section',
          code: 'invalid_request',
          message: 'No section by that id.',
        );
        helper.hold('set_session_section');

        final moving = controller.setSessionSection('a', 's1');
        expect(controller.settings.sessionSections, {'a': 's1'});

        helper.letGo('set_session_section');
        expect(await moving, isFalse);
        expect(controller.settings.sessionSections, isEmpty);
        expect(controller.operationError, isNotNull);
      });
    });

    group('a pin counts at once', () {
      Map<String, Object?> listed({
        bool pinned = false,
        List<String> notRunning = const [],
      }) => snapshotJson(
        topConsumers: [
          topConsumerJson(programName: 'aaa', cpuCores: 0.9, pid: 1),
          topConsumerJson(programName: 'bbb', cpuCores: 0.5, pid: 2),
          topConsumerJson(
            programName: 'ccc',
            cpuCores: 0.3,
            pid: 3,
            pinned: pinned,
          ),
        ],
        pinnedNotRunning: notRunning,
      );
      List<String> order(AppController controller) => [
        for (final consumer in controller.topConsumers)
          '${consumer.programName}${consumer.pinned ? '*' : ''}',
      ];

      test(
        'a program pinned goes up at the press, until the helper says it',
        () async {
          final controller = await connected();
          helper.publish(listed());
          await pumpEventQueue();
          helper.reply('set_process_pin', {});
          helper.hold('set_process_pin');

          final pinning = controller.setProcessPin('ccc', pinned: true);

          expect(order(controller), ['ccc*', 'aaa', 'bbb']);
          // A snapshot the helper made before the press says the old word.
          helper.publish(listed());
          await pumpEventQueue();
          expect(order(controller), ['ccc*', 'aaa', 'bbb']);

          helper.letGo('set_process_pin');
          await pinning;
          // The first snapshot after the answer is the helper's word.
          helper.publish(listed());
          await pumpEventQueue();
          expect(order(controller), ['aaa', 'bbb', 'ccc']);
        },
      );

      test('a pin let go on a program not running takes its line', () async {
        final controller = await connected();
        helper.publish(listed(notRunning: ['ddd']));
        await pumpEventQueue();
        helper.reply('set_process_pin', {});
        helper.hold('set_process_pin');

        unawaited(controller.setProcessPin('ddd', pinned: false));

        expect(controller.pinnedNotRunning, isEmpty);
        helper.letGo('set_process_pin');
      });

      test('a refused pin goes back', () async {
        final controller = await connected();
        helper.publish(listed(pinned: true));
        await pumpEventQueue();
        expect(order(controller), ['aaa', 'bbb', 'ccc*']);
        helper.refuse(
          'set_process_pin',
          code: 'invalid_request',
          message: 'No program by that name.',
        );
        helper.hold('set_process_pin');

        final letting = controller.setProcessPin('ccc', pinned: false);
        expect(order(controller), ['aaa', 'bbb', 'ccc']);

        helper.letGo('set_process_pin');
        await letting;
        expect(order(controller), ['aaa', 'bbb', 'ccc*']);
        expect(controller.operationError, isNotNull);
      });
    });

    group('a length counts at once', () {
      Map<String, Object?> listed(int rows, {int pinned = 0}) => snapshotJson(
        settings: settingsJson(compactProcessRows: rows),
        topConsumers: [
          for (var index = 0; index < pinned; index += 1)
            topConsumerJson(
              programName: 'pin$index',
              cpuCores: 0.01,
              pid: 100 + index,
              pinned: true,
            ),
          for (var index = rows; index > 0; index -= 1)
            topConsumerJson(
              programName: 'p$index',
              cpuCores: index / 100,
              pid: 400 + index,
            ),
        ],
      );
      List<String> names(AppController controller) => [
        for (final consumer in controller.topConsumers) consumer.programName,
      ];

      test(
        'a shorter list is cut at the press, until the helper says it',
        () async {
          final controller = await connected();
          helper.publish(listed(7, pinned: 6));
          await pumpEventQueue();
          helper.reply('change_setting', {});
          helper.hold('change_setting');

          final cutting = controller.changeSetting(
            HelperSetting.processRows,
            5,
          );

          expect(controller.settings.compactProcessRows, 5);
          expect(controller.processRowsAsked, isTrue);
          // As the helper cuts: so many pinned, so many of the rest.
          expect(names(controller), [
            'pin0', 'pin1', 'pin2', 'pin3', 'pin4', //
            'p7', 'p6', 'p5', 'p4', 'p3',
          ]);
          expect(controller.pinnedHidden, 1);
          // A snapshot the helper made before the press says the old word.
          helper.publish(listed(7, pinned: 6));
          await pumpEventQueue();
          expect(controller.settings.compactProcessRows, 5);
          expect(names(controller), hasLength(10));

          helper.letGo('change_setting');
          await cutting;
          // The first snapshot after the answer is the helper's word.
          helper.publish(listed(10));
          await pumpEventQueue();
          expect(controller.settings.compactProcessRows, 10);
          expect(controller.processRowsAsked, isFalse);
          expect(names(controller), hasLength(10));
        },
      );

      /// The owner's word of 2026-11-06, «показывать всегда 10 рядов» and
      /// «сирот надо показать всех»: the cut at the press counts rows as the
      /// helper does — three `node` of one session are one — and keeps every
      /// orphan.
      test('the cut at the press counts rows and keeps the orphans', () async {
        final controller = await connected();
        const at = '2026-11-06T07:00:00Z';
        helper.publish(
          snapshotJson(
            settings: settingsJson(compactProcessRows: 7),
            topConsumers: [
              for (var index = 1; index <= 3; index += 1)
                topConsumerJson(
                  programName: 'node',
                  cpuCores: 0.3,
                  pid: 800 + index,
                  startedAt: at,
                  sessionId: 'session-a',
                ),
              for (var index = 6; index > 0; index -= 1)
                topConsumerJson(
                  programName: 'p$index',
                  cpuCores: index / 100,
                  pid: 400 + index,
                  startedAt: at,
                ),
              for (var index = 1; index <= 6; index += 1)
                topConsumerJson(
                  programName: 'o$index',
                  cpuCores: 0,
                  pid: 900 + index,
                  startedAt: at,
                  sessionId: 'session-a',
                  orphaned: true,
                ),
            ],
          ),
        );
        await pumpEventQueue();
        helper.reply('change_setting', {});
        helper.hold('change_setting');

        final cutting = controller.changeSetting(HelperSetting.processRows, 5);

        expect(names(controller), [
          'node', 'node', 'node', 'p6', 'p5', 'p4', 'p3', //
          'o1', 'o2', 'o3', 'o4', 'o5', 'o6',
        ]);
        helper.letGo('change_setting');
        await cutting;
      });

      /// A pin pressed places the list anew before the helper does: a daemon
      /// at work and a busy orphan stay in their groups under the busy rows,
      /// where the helper has them (task 524).
      test('a pin pressed keeps the daemons and the orphans below', () async {
        final controller = await connected();
        const at = '2026-12-26T00:00:00Z';
        Map<String, Object?> row(
          String program,
          int pid,
          double cores, {
          bool orphaned = false,
          String? buildDaemon,
        }) => topConsumerJson(
          programName: program,
          cpuCores: cores,
          pid: pid,
          startedAt: at,
          sessionId: orphaned ? 'session-a' : null,
          orphaned: orphaned,
          buildDaemon: buildDaemon,
        );
        helper.publish(
          snapshotJson(
            topConsumers: [
              row('grep', 1, 0.3),
              row('zsh', 2, 0.1),
              row('java', 3, 6, orphaned: true, buildDaemon: 'gradle'),
              row('flutter_tester', 4, 8, orphaned: true),
            ],
          ),
        );
        await pumpEventQueue();
        helper.reply('set_process_pin', {});
        helper.hold('set_process_pin');

        final pinning = controller.setProcessPin('zsh', pinned: true);

        expect(names(controller), ['zsh', 'grep', 'java', 'flutter_tester']);
        helper.letGo('set_process_pin');
        await pinning;
      });

      test(
        'a longer list says so at the press and waits for its rows',
        () async {
          final controller = await connected();
          helper.publish(listed(5));
          await pumpEventQueue();
          helper.reply('change_setting', {});
          helper.hold('change_setting');

          final growing = controller.changeSetting(
            HelperSetting.processRows,
            7,
          );

          expect(controller.settings.compactProcessRows, 7);
          expect(controller.processRowsAsked, isTrue);
          // Rows the helper has not sent cannot be shown.
          expect(names(controller), ['p5', 'p4', 'p3', 'p2', 'p1']);

          helper.letGo('change_setting');
          await growing;
          expect(controller.processRowsAsked, isTrue);
          helper.publish(listed(7));
          await pumpEventQueue();
          expect(controller.processRowsAsked, isFalse);
          expect(names(controller), hasLength(7));
        },
      );

      test('a refused length goes back', () async {
        final controller = await connected();
        helper.publish(listed(7));
        await pumpEventQueue();
        helper.refuse(
          'change_setting',
          code: 'invalid_request',
          message: 'No such length.',
        );
        helper.hold('change_setting');

        final cutting = controller.changeSetting(HelperSetting.processRows, 5);
        expect(names(controller), hasLength(5));

        helper.letGo('change_setting');
        await cutting;
        expect(controller.settings.compactProcessRows, 7);
        expect(controller.processRowsAsked, isFalse);
        expect(names(controller), hasLength(7));
        expect(controller.operationError, isNotNull);
      });
    });

    group('a sleep choice counts at once', () {
      Map<String, Object?> sleeping(String mode, {bool lid = false}) =>
          snapshotJson(
            settings: settingsJson(sleepMode: mode, lidHoldEnabled: lid),
          );

      test('the mode and the lid stand at the press, until the helper says '
          'them', () async {
        final controller = await connected();
        helper.publish(sleeping('agents_only'));
        await pumpEventQueue();
        helper.reply('change_setting', {});
        helper.hold('change_setting');
        var told = 0;
        controller.addListener(() => told++);

        final choosing = controller.changeSetting(
          HelperSetting.sleepMode,
          SleepMode.always,
        );
        final holding = controller.changeSetting(HelperSetting.lidHold, true);

        expect(controller.settings.sleepMode, SleepMode.always);
        expect(controller.settings.lidHoldEnabled, isTrue);
        expect(told, greaterThan(0), reason: 'the screen is told at once');
        // A snapshot the helper made before the press says the old word.
        helper.publish(sleeping('agents_only'));
        await pumpEventQueue();
        expect(controller.settings.sleepMode, SleepMode.always);
        expect(controller.settings.lidHoldEnabled, isTrue);

        helper.letGo('change_setting');
        await choosing;
        await holding;
        // The first snapshot after the answer is the helper's word, even
        // when another window changed it meanwhile.
        helper.publish(sleeping('off'));
        await pumpEventQueue();
        expect(controller.settings.sleepMode, SleepMode.off);
        expect(controller.settings.lidHoldEnabled, isFalse);
      });

      test('a refused mode goes back', () async {
        final controller = await connected();
        helper.publish(sleeping('agents_only', lid: true));
        await pumpEventQueue();
        helper.refuse(
          'change_setting',
          code: 'invalid_request',
          message: 'No such mode.',
        );
        helper.hold('change_setting');

        final choosing = controller.changeSetting(
          HelperSetting.sleepMode,
          SleepMode.off,
        );
        final holding = controller.changeSetting(HelperSetting.lidHold, false);
        expect(controller.settings.sleepMode, SleepMode.off);
        expect(controller.settings.lidHoldEnabled, isFalse);

        helper.letGo('change_setting');
        await choosing;
        await holding;
        expect(controller.settings.sleepMode, SleepMode.agentsOnly);
        expect(controller.settings.lidHoldEnabled, isTrue);
        expect(controller.operationError, isNotNull);
      });
    });

    // Task 383: the form of a routine on events marks those it would wait for
    // in vain.
    group('the events that never come as things stand', () {
      Map<String, Object?> rule(String id, [String grade = 'medium']) => {
        'id': id,
        'sensitivities': ['off', 'low', 'medium', 'high'],
        'sensitivity': grade,
        'hold_seconds': 0,
        'cooldown_seconds': 900,
      };
      Future<AppController> told(
        Map<String, Object?> snapshot, {
        String power = 'medium',
      }) async {
        helper.reply('describe_rules', {
          'rules': [rule('low_power_mode', power), rule('low_disk_space')],
        });
        final controller = await connected();
        helper.publish(snapshot);
        await pumpEventQueue();
        return controller;
      }

      test('none while every rule is on', () async {
        expect((await told(snapshotJson())).deafEvents, isEmpty);
      });

      test('a rule turned off', () async {
        final controller = await told(
          snapshotJson(
            settings: {
              ...settingsJson(),
              'rule_sensitivities': {'low_power_mode': 'off'},
            },
          ),
          power: 'off',
        );
        expect(controller.deafEvents, {'low_power_mode': RoutineDeafness.off});
      });

      test(
        'the disk with every number nought, and not with one left',
        () async {
          Map<String, Object?> numbers({required int criticalGib}) =>
              snapshotJson()
                ..['helper_values'] = {
                  'incidents.low_disk_space.warns_gib': 0,
                  'incidents.low_disk_space.warns_percent': 0,
                  'incidents.low_disk_space.critical_gib': criticalGib,
                  'incidents.low_disk_space.critical_percent': 0,
                };
          final controller = await told(numbers(criticalGib: 0));
          expect(controller.deafEvents, {
            'low_disk_space': RoutineDeafness.off,
          });
          helper.publish(numbers(criticalGib: 3));
          await pumpEventQueue();
          expect(controller.deafEvents, isEmpty);
        },
      );

      test('all of them while saqlume watches nothing', () async {
        final deaf = (await told(
          snapshotJson(
            settings: {...settingsJson(), 'monitoring_enabled': false},
          ),
        )).deafEvents;
        expect(deaf.keys, routineEventKinds.keys);
        expect(deaf.values.toSet(), {RoutineDeafness.monitoring});
      });
    });

    group('a sensitivity counts at once', () {
      Map<String, Object?> described(String sensitivity) => {
        'rules': [
          {
            'id': 'identical_descendants',
            'sensitivities': ['off', 'low', 'medium', 'high'],
            'sensitivity': sensitivity,
            'hold_seconds': 0,
            'cooldown_seconds': 900,
          },
        ],
      };
      Map<String, Object?> graded(Map<String, String> grades) => snapshotJson(
        settings: {...settingsJson(), 'rule_sensitivities': grades},
      );
      RuleSensitivity? running(AppController controller) =>
          controller.rules.single.sensitivity;

      test('the rule runs at it from the press, until the helper says '
          'it', () async {
        helper.reply('describe_rules', described('medium'));
        final controller = await connected();
        helper.publish(snapshotJson());
        await pumpEventQueue();
        expect(running(controller), RuleSensitivity.medium);
        helper.reply('change_setting', settingsJson());
        helper.hold('change_setting');
        var told = 0;
        controller.addListener(() => told++);

        final choosing = controller.changeSetting(
          HelperSetting.incident('identical_descendants'),
          RuleSensitivity.off,
        );

        expect(running(controller), RuleSensitivity.off);
        expect(told, greaterThan(0), reason: 'the screen is told at once');
        // A description the helper gave before the press says the old word.
        await controller.refreshRules();
        expect(running(controller), RuleSensitivity.off);

        helper.letGo('change_setting');
        await choosing;
        expect(running(controller), RuleSensitivity.off);
        // The helper's word, and a description still from before it.
        helper.hold('describe_rules');
        helper.reply('describe_rules', described('off'));
        helper.publish(graded({'identical_descendants': 'off'}));
        await pumpEventQueue();
        expect(running(controller), RuleSensitivity.off);
        helper.letGo('describe_rules');
        await pumpEventQueue();
        expect(running(controller), RuleSensitivity.off);
      });

      /// By a session or a hand in the file, too: the numbers an incident is
      /// explained by are of the settings in force (task 559).
      test('the rules are asked for again when what they go by '
          'changes', () async {
        helper.reply('describe_rules', described('medium'));
        final controller = await connected();
        helper.publish(snapshotJson());
        await pumpEventQueue();
        int asked() => helper.requests
            .where((request) => request.type == 'describe_rules')
            .length;
        final before = asked();
        helper.publish(snapshotJson());
        await pumpEventQueue();
        expect(asked(), before);

        for (final (index, settings) in [
          settingsJson(telegramUpdateSeconds: 300),
          settingsJson(telegramUpdateSeconds: 300, lidHoldTimeLimitSeconds: 60),
          settingsJson(theme: 'dark'),
        ].indexed) {
          for (var i = 0; i < 2; i++) {
            helper.publish(snapshotJson(settings: settings));
            await pumpEventQueue();
          }
          expect(asked(), before + index + 1);
        }
        helper.publish(graded({'identical_descendants': 'high'}));
        await pumpEventQueue();
        expect(asked(), before + 4);
        // The charge the lid is let go at is no setting of the snapshot's own
        // settings (task 562).
        for (var i = 0; i < 2; i++) {
          helper.publish(
            snapshotJson(
              settings: {
                ...settingsJson(),
                'rule_sensitivities': {'identical_descendants': 'high'},
              },
              helperValues: {'sleep.lid_release_charge': 40},
            ),
          );
          await pumpEventQueue();
        }
        expect(asked(), before + 5);
        // Described at medium still, and running at what is in force.
        helper.publish(graded({}));
        expect(controller.rules, hasLength(1));
      });

      test('a refused sensitivity goes back', () async {
        helper.reply('describe_rules', described('medium'));
        final controller = await connected();
        helper.publish(snapshotJson());
        await pumpEventQueue();
        helper.refuse(
          'change_setting',
          code: 'invalid_request',
          message: 'No such level.',
        );
        helper.hold('change_setting');

        final choosing = controller.changeSetting(
          HelperSetting.incident('identical_descendants'),
          RuleSensitivity.high,
        );
        expect(running(controller), RuleSensitivity.high);

        helper.letGo('change_setting');
        await choosing;
        expect(running(controller), RuleSensitivity.medium);
        expect(controller.operationError, isNotNull);
      });
    });

    group('a hook press shows it is under way', () {
      test('the row says which press until the helper answers', () async {
        helper
          ..reply('describe_hooks', {'hooks': <Object?>[]})
          ..reply('install_hook', const {'vendor': 'codex'})
          ..reply('remove_hook', const {'vendor': 'agy'})
          ..hold('install_hook')
          ..hold('remove_hook');
        final controller = await connected();
        var told = 0;
        controller.addListener(() => told++);

        final installing = controller.installHook(AgentVendor.codex);
        final removing = controller.removeHook(AgentVendor.agy);

        expect(controller.isInstallingHook(AgentVendor.codex), isTrue);
        expect(controller.isRemovingHook(AgentVendor.codex), isFalse);
        expect(controller.isRemovingHook(AgentVendor.agy), isTrue);
        expect(controller.isInstallingHook(AgentVendor.claude), isFalse);
        expect(told, greaterThan(0), reason: 'the screen is told at once');

        helper.letGo('install_hook');
        await installing;
        expect(controller.isInstallingHook(AgentVendor.codex), isFalse);
        expect(controller.isRemovingHook(AgentVendor.agy), isTrue);

        helper.letGo('remove_hook');
        await removing;
        expect(controller.isRemovingHook(AgentVendor.agy), isFalse);
      });

      test('a refused press is not under way any more', () async {
        helper
          ..refuse(
            'install_hook',
            code: 'hook_config_unreadable',
            message: 'The file cannot be read.',
          )
          ..hold('install_hook');
        final controller = await connected();

        final installing = controller.installHook(AgentVendor.codex);
        expect(controller.isInstallingHook(AgentVendor.codex), isTrue);

        helper.letGo('install_hook');
        await installing;
        expect(controller.isInstallingHook(AgentVendor.codex), isFalse);
        expect(controller.operationError, isNotNull);
      });
    });

    test(
      'opening at login shows it is under way until macOS answers',
      () async {
        host
          ..reply('setMainAppLoginEnabled', 'enabled')
          ..hold('setMainAppLoginEnabled');
        final controller = await connected();
        var told = 0;
        controller.addListener(() => told++);

        final changing = controller.setLoginItemEnabled(true);

        expect(controller.isChangingLoginItem, isTrue);
        expect(told, greaterThan(0), reason: 'the screen is told at once');

        host.letGo('setMainAppLoginEnabled');
        await changing;
        expect(controller.isChangingLoginItem, isFalse);
        expect(controller.loginItemRegistration, NativeServiceStatus.enabled);
      },
    );

    group('a section counts at once', () {
      final regress = agentSectionJson(
        's1',
        folder: '~/d/tez',
        name: 'регресс',
      );
      Map<String, Object?> withSections(
        List<Map<String, Object?>> sections, {
        Map<String, String>? placed,
      }) => snapshotJson(
        settings: settingsJson(
          agentSections: sections,
          sessionSections: placed,
        ),
      );
      List<String> names(AppController controller) => [
        for (final section in controller.settings.agentSections)
          '${section.id} ${section.name}',
      ];

      test('made, renamed and deleted at the press, until the helper says '
          'it', () async {
        final controller = await connected();
        helper.publish(withSections([regress]));
        await pumpEventQueue();
        helper
          ..reply('set_agent_section', {})
          ..hold('set_agent_section');
        var told = 0;
        controller.addListener(() => told++);

        final making = controller.setAgentSection(
          's2',
          folder: '~/d/tez',
          name: 'спринт',
        );
        expect(names(controller), ['s1 регресс', 's2 спринт']);
        expect(told, greaterThan(0), reason: 'the screen is told at once');

        final renaming = controller.setAgentSection(
          's1',
          folder: '~/d/tez',
          name: 'релиз',
        );
        expect(names(controller), ['s1 релиз', 's2 спринт']);
        // A snapshot the helper made before the presses says the old word.
        helper.publish(withSections([regress]));
        await pumpEventQueue();
        expect(names(controller), ['s1 релиз', 's2 спринт']);

        final deleting = controller.deleteAgentSection('s2');
        expect(names(controller), ['s1 релиз']);

        helper.letGo('set_agent_section');
        expect(await making, isTrue);
        expect(await renaming, isTrue);
        expect(await deleting, isTrue);
        expect(names(controller), ['s1 релиз']);
        // Answered: what the helper says next is its word.
        helper.publish(withSections([regress]));
        await pumpEventQueue();
        expect(names(controller), ['s1 регресс']);
      });

      test('a section deleted at the press lets its sessions go', () async {
        final controller = await connected();
        helper.publish(withSections([regress], placed: {'a': 's1'}));
        await pumpEventQueue();
        helper
          ..reply('set_agent_section', {})
          ..hold('set_agent_section');

        final deleting = controller.deleteAgentSection('s1');

        expect(controller.settings.agentSections, isEmpty);
        expect(controller.settings.sessionSections, isEmpty);

        helper.letGo('set_agent_section');
        await deleting;
      });

      test('a refused section goes back', () async {
        final controller = await connected();
        helper.publish(withSections([regress]));
        await pumpEventQueue();
        helper
          ..refuse(
            'set_agent_section',
            code: 'agent_sections_full',
            message: 'No room for another section.',
          )
          ..hold('set_agent_section');

        final making = controller.setAgentSection(
          's2',
          folder: '~/d/tez',
          name: 'спринт',
        );
        final deleting = controller.deleteAgentSection('s1');
        expect(names(controller), ['s2 спринт']);

        helper.letGo('set_agent_section');
        expect(await making, isFalse);
        expect(await deleting, isFalse);
        expect(names(controller), ['s1 регресс']);
        expect(controller.operationError, isNotNull);
      });

      test('the session it is made for stands in it from the press', () async {
        final controller = await connected();
        helper.publish(withSections([regress]));
        await pumpEventQueue();
        helper
          ..reply('set_agent_section', {})
          ..reply('set_session_section', {})
          ..hold('set_agent_section');

        final making = controller.setAgentSection(
          's2',
          folder: '~/d/tez',
          name: 'спринт',
          taking: 'a',
        );
        expect(controller.settings.sessionSections, {'a': 's2'});

        helper.letGo('set_agent_section');
        expect(await making, isTrue);
        expect(controller.settings.sessionSections, {'a': 's2'});
        expect(
          helper.requests
              .where((r) => r.type == 'set_session_section')
              .single
              .payload,
          {'session_id': 'a', 'section_id': 's2'},
        );
      });

      test('a section refused takes its session back', () async {
        final controller = await connected();
        helper.publish(withSections([regress], placed: {'a': 's1'}));
        await pumpEventQueue();
        helper
          ..refuse(
            'set_agent_section',
            code: 'agent_sections_full',
            message: 'No room for another section.',
          )
          ..hold('set_agent_section');

        final making = controller.setAgentSection(
          's2',
          folder: '~/d/tez',
          name: 'спринт',
          taking: 'a',
        );
        expect(controller.settings.sessionSections, {'a': 's2'});

        helper.letGo('set_agent_section');
        expect(await making, isFalse);
        expect(controller.settings.sessionSections, {'a': 's1'});
        expect(
          helper.requests.where((r) => r.type == 'set_session_section'),
          isEmpty,
        );
      });
    });

    group('a fold counts at once', () {
      Map<String, Object?> folds(List<String> folded) =>
          snapshotJson(settings: settingsJson(compactFolded: folded));

      test('the panel folds at the press, until the helper says it', () async {
        final controller = await connected();
        helper.publish(folds(['charts']));
        await pumpEventQueue();
        helper.reply('set_panel_fold', {});
        helper.hold('set_panel_fold');
        var told = 0;
        controller.addListener(() => told++);

        final folding = controller.setPanelFold('agents_at_work', folded: true);
        final opening = controller.setPanelFold('charts', folded: false);

        expect(controller.settings.compactFolded, ['agents_at_work']);
        expect(told, greaterThan(0), reason: 'the screen is told at once');
        // A snapshot the helper made before the press says the old word.
        helper.publish(folds(['charts']));
        await pumpEventQueue();
        expect(controller.settings.compactFolded, ['agents_at_work']);

        helper.letGo('set_panel_fold');
        await folding;
        await opening;
        // The first snapshot after the answer is the helper's word, even
        // when another window changed it meanwhile.
        helper.publish(folds(['charts_clockless']));
        await pumpEventQueue();
        expect(controller.settings.compactFolded, ['charts_clockless']);
      });

      test('a refused fold goes back', () async {
        final controller = await connected();
        helper.publish(folds(const []));
        await pumpEventQueue();
        helper.refuse(
          'set_panel_fold',
          code: 'invalid_request',
          message: 'No fold by that name.',
        );
        helper.hold('set_panel_fold');

        final folding = controller.setPanelFold('charts', folded: true);
        expect(controller.settings.compactFolded, ['charts']);

        helper.letGo('set_panel_fold');
        await folding;
        expect(controller.settings.compactFolded, isEmpty);
        expect(controller.operationError, isNotNull);
      });
    });

    /// The owner's answer to a question of permission pressed in the
    /// Conversation (task 195): the question's number and the answer's go
    /// to the helper; whether the guard took it comes back, null when the
    /// helper refused it.
    group('an answer to a question of permission', () {
      final offered = PermissionAsk(
        tool: 'Bash',
        what: 'git add *',
        at: DateTime.utc(2026, 12, 9, 10),
        id: 'q1',
        sessionId: 's1',
        options: const [
          PermissionOption(PermissionOptionKind.allow),
          PermissionOption(PermissionOptionKind.deny),
        ],
      );

      test('names the question and the answer', () async {
        final controller = await connected();
        helper.reply('answer_permission', {'taken': true});
        final before = helper.requests.length;

        expect(await controller.answerPermission(offered, 1), isTrue);
        final asked = helper.requests.sublist(before).single;
        expect(asked.type, 'answer_permission');
        expect(asked.payload, {
          'vendor': 'claude',
          'session_id': 's1',
          'id': 'q1',
          'option': 1,
        });

        helper.reply('answer_permission', {'taken': false});
        expect(await controller.answerPermission(offered, 0), isFalse);
      });

      test(
        'refused, it did not get there; with no number, it is late',
        () async {
          final controller = await connected();
          helper.refuse(
            'answer_permission',
            code: 'forbidden',
            message: 'Only the window answers.',
          );
          expect(await controller.answerPermission(offered, 0), isNull);
          expect(controller.operationError, isNotNull);

          final before = helper.requests.length;
          expect(await controller.answerPermission(offered.bare, 0), isFalse);
          expect(helper.requests.sublist(before), isEmpty);
        },
      );
    });

    /// The owner's Esc on a picker's card (task 209): the picker named, no
    /// answers; whether the guard took it comes back, null when it did not
    /// reach the helper — an older helper knows no such route.
    group('Esc on a picker', () {
      final picker = PendingPicker(
        id: 'p1',
        sessionId: 's1',
        since: DateTime.utc(2026, 12, 10, 10),
        questions: const [
          PickerQuestion(
            question: 'Which colour?',
            options: [PickerOption(label: 'Red')],
          ),
        ],
      );

      test('names the picker and nothing else', () async {
        final controller = await connected();
        helper.reply('decline_picker', {'taken': true});
        final before = helper.requests.length;

        expect(await controller.declinePicker(picker), isTrue);
        final asked = helper.requests.sublist(before).single;
        expect(asked.type, 'decline_picker');
        expect(asked.payload, {
          'vendor': 'claude',
          'session_id': 's1',
          'id': 'p1',
        });

        helper.reply('decline_picker', {'taken': false});
        expect(await controller.declinePicker(picker), isFalse);
      });

      test('refused, it did not get there', () async {
        final controller = await connected();
        helper.refuse(
          'decline_picker',
          code: 'unknown_route',
          message: 'No such route.',
        );
        expect(await controller.declinePicker(picker), isNull);
      });

      // «Submit» with a question unanswered, as the terminal's (the owner,
      // 2026-12-10): null in its place, for the guard to leave it out.
      test('answers a question unanswered with null', () async {
        final controller = await connected();
        helper.reply('answer_picker', {'taken': true});
        final before = helper.requests.length;

        expect(await controller.answerPicker(picker, [null]), isTrue);
        final asked = helper.requests.sublist(before).single;
        expect(asked.type, 'answer_picker');
        expect(asked.payload, {
          'vendor': 'claude',
          'session_id': 's1',
          'id': 'p1',
          'answers': [null],
        });
      });
    });

    group('a pinned device counts at once', () {
      Map<String, Object?> pins(List<String> pinned) =>
          snapshotJson(settings: settingsJson(pinnedDevices: pinned));

      test('the panel pins at the press, until the helper says it', () async {
        final controller = await connected();
        helper.publish(pins(['Medium_Phone_API_36.1']));
        await pumpEventQueue();
        helper.reply('set_device_pin', {});
        helper.hold('set_device_pin');

        final pinning = controller.setDevicePin('Pixel_4', pinned: true);
        final letting = controller.setDevicePin(
          'Medium_Phone_API_36.1',
          pinned: false,
        );

        expect(controller.settings.pinnedDevices, ['Pixel_4']);
        expect(
          helper.requests
              .where((request) => request.type == 'set_device_pin')
              .map((request) => request.payload),
          [
            {'device': 'Pixel_4', 'pinned': true},
            {'device': 'Medium_Phone_API_36.1', 'pinned': false},
          ],
        );
        // A snapshot the helper made before the press says the old word.
        helper.publish(pins(['Medium_Phone_API_36.1']));
        await pumpEventQueue();
        expect(controller.settings.pinnedDevices, ['Pixel_4']);

        helper.letGo('set_device_pin');
        await pinning;
        await letting;
        helper.publish(pins(['Pixel_4']));
        await pumpEventQueue();
        expect(controller.settings.pinnedDevices, ['Pixel_4']);
      });

      test('a refused pin goes back', () async {
        final controller = await connected();
        helper.publish(pins(const []));
        await pumpEventQueue();
        helper.refuse(
          'set_device_pin',
          code: 'invalid_request',
          message: 'No device by that name.',
        );
        helper.hold('set_device_pin');

        final pinning = controller.setDevicePin('Pixel_4', pinned: true);
        expect(controller.settings.pinnedDevices, ['Pixel_4']);

        helper.letGo('set_device_pin');
        await pinning;
        expect(controller.settings.pinnedDevices, isEmpty);
        expect(controller.operationError, isNotNull);
      });
    });

    group('a press on a calling row counts at once', () {
      String robot(AppController controller) => controller.statusAgents.name;
      Map<String, Object?> calling({
        String attention = 'unseen',
        String since = '2026-08-24T08:30:00.000Z',
        List<String> muted = const [],
      }) => snapshotJson(
        agents: [
          agentSessionJson(
            id: 's1',
            state: 'waitingInput',
            waitingSince: since,
            attention: attention,
          ),
        ],
        settings: settingsJson(mutedSessions: muted),
      );
      SessionAttention? attentionOf(AppController controller) =>
          controller.agentRows.singleWhere((row) => row.id == 's1').attention;

      test('a row seen is seen at once, until the helper says it', () async {
        final controller = await connected();
        helper.publish(calling());
        await pumpEventQueue();
        expect(robot(controller), 'calling');
        var told = 0;
        controller.addListener(() => told++);
        helper.hold('acknowledge_session');

        final seen = controller.acknowledgeSession('s1');

        expect(attentionOf(controller), SessionAttention.seen);
        expect(
          robot(controller),
          'waiting',
          reason: 'the robot stops calling at once',
        );
        expect(told, greaterThan(0), reason: 'the screen is told at once');

        // A snapshot the helper made before the press says the old word.
        helper.publish(calling());
        await pumpEventQueue();
        expect(attentionOf(controller), SessionAttention.seen);
        expect(robot(controller), 'waiting');

        helper.letGo('acknowledge_session');
        await seen;
        helper.publish(calling(attention: 'seen'));
        await pumpEventQueue();
        expect(attentionOf(controller), SessionAttention.seen);

        // Once it agrees, the helper's word is the word again: the next
        // time the agent stops, the row calls anew.
        helper.publish(calling(since: '2026-08-24T08:40:00.000Z'));
        await pumpEventQueue();
        expect(attentionOf(controller), SessionAttention.unseen);
        expect(robot(controller), 'calling');
      });

      test('a row the helper will not mark calls again', () async {
        final controller = await connected();
        helper.publish(calling());
        await pumpEventQueue();
        helper.refuse(
          'acknowledge_session',
          code: 'request_failed',
          message: 'The helper request could not be completed',
        );

        final seen = controller.acknowledgeSession('s1');
        expect(attentionOf(controller), SessionAttention.seen);

        await seen;
        expect(attentionOf(controller), SessionAttention.unseen);
        expect(robot(controller), 'calling');
        expect(controller.operationError, isNotNull);
      });

      test('a silence stops the robot calling at once', () async {
        final controller = await connected();
        helper.publish(calling());
        await pumpEventQueue();
        helper.hold('set_session_tracking');

        final silence = controller.setSessionTracking('s1', muted: true);

        expect(robot(controller), 'none');
        helper.letGo('set_session_tracking');
        await silence;
      });
    });

    test('a session is made Saqlume\'s by its id or by its job', () async {
      helper.reply('set_session_own', {});
      final controller = await connected();

      expect(
        await controller.setSessionOwn(sessionId: 'session-1', own: true),
        isTrue,
      );
      expect(
        await controller.setSessionOwn(jobId: 'ab12cd34', own: true),
        isTrue,
      );
      expect(
        await controller.setSessionOwn(sessionId: 'session-1', own: false),
        isTrue,
      );
      helper.refuse('set_session_own', code: 'invalid_payload', message: 'no');
      expect(
        await controller.setSessionOwn(jobId: 'ab12cd34', own: true),
        isFalse,
      );

      final payloads = helper.requests
          .where((request) => request.type == 'set_session_own')
          .map((request) => request.payload)
          .toList();
      expect(payloads, [
        {'session_id': 'session-1', 'own': true},
        {'job_id': 'ab12cd34', 'own': true},
        {'session_id': 'session-1', 'own': false},
        {'job_id': 'ab12cd34', 'own': true},
      ]);
    });

    test('the owner\'s sections travel on their own routes', () async {
      for (final type in [
        'set_agent_section',
        'set_session_section',
        'set_section_order',
        'set_section_colour',
      ]) {
        helper.reply(type, {});
      }
      final controller = await connected();

      expect(
        await controller.setAgentSection(
          's1',
          folder: '~/d/tez',
          name: 'регресс',
        ),
        isTrue,
      );
      expect(await controller.deleteAgentSection('s1'), isTrue);
      expect(await controller.setSessionSection('session-1', 's1'), isTrue);
      expect(await controller.setSessionSection('session-1', null), isTrue);
      await controller.setSectionOrder([
        'agents_section:s1',
        'agents_folder:85',
      ]);
      await controller.setSectionColour('agents_section:s1', 'green');
      await controller.setSectionColour('agents_section:s1', null);
      await controller.setSectionColour(
        'agents_folder:85',
        'red',
        path: '~/d/tez',
      );

      Iterable<Map<String, Object?>> sent(String type) => helper.requests
          .where((request) => request.type == type)
          .map((request) => request.payload);
      expect(sent('set_agent_section'), [
        {'id': 's1', 'folder': '~/d/tez', 'name': 'регресс'},
        {'id': 's1', 'name': null},
      ]);
      expect(sent('set_session_section'), [
        {'session_id': 'session-1', 'section_id': 's1'},
        {'session_id': 'session-1', 'section_id': null},
      ]);
      expect(sent('set_section_order'), [
        {
          'names': ['agents_section:s1', 'agents_folder:85'],
        },
      ]);
      expect(sent('set_section_colour'), [
        {'name': 'agents_section:s1', 'colour': 'green'},
        {'name': 'agents_section:s1', 'colour': null},
        {'name': 'agents_folder:85', 'colour': 'red', 'path': '~/d/tez'},
      ]);
    });

    /// The panel draws the menu from a snapshot, and the helper may have moved
    /// past it: the owner is told which of these it was, in his language.
    test('a refused move says why in the app\'s words', () async {
      final controller = await connected();

      helper.refuse(
        'set_session_section',
        code: 'agent_section_in_another_folder',
        message: 'LITERAL',
      );
      expect(await controller.setSessionSection('session-1', 's1'), isFalse);
      expect(controller.operationError, 'That tag belongs to another folder.');

      for (final (code, said) in [
        ('agent_section_unknown', 'That tag is no longer there.'),
        ('agent_session_unknown', 'That session is no longer there.'),
        (
          'agent_sections_full',
          'There are 64 tags already — no more will fit.',
        ),
        (
          'settings_too_large',
          'The settings would no longer fit in their file.',
        ),
      ]) {
        helper.refuse('set_agent_section', code: code, message: 'LITERAL');
        expect(
          await controller.setAgentSection('s1', folder: '~/d', name: 'x'),
          isFalse,
        );
        expect(controller.operationError, said, reason: code);
      }
    });
  });

  /// The chart colours its height by the load rule's thresholds, so the
  /// catalogue is asked for as soon as the helper answers, and the bands come
  /// from it — or from the rule's medium setting until it has.
  group('the load bands the chart is coloured by', () {
    Map<String, Object?> loadRule({
      required double opens,
      required double stays,
    }) => {
      'id': 'host_cpu_sustained',
      'sensitivities': ['low', 'medium', 'high'],
      'sensitivity': 'high',
      'hold_seconds': 300,
      'cooldown_seconds': 900,
      'thresholds': [
        {'role': 'opens', 'unit': 'percentOfMachine', 'number': opens},
        {'role': 'staysOpen', 'unit': 'percentOfMachine', 'number': stays},
      ],
    };

    test('come from the rule once the helper has described it', () async {
      helper.reply('describe_rules', {
        'rules': [loadRule(opens: 70, stays: 60)],
      });

      final controller = await connected();

      expect(
        helper.requests.where((request) => request.type == 'describe_rules'),
        isNotEmpty,
        reason: 'asked for at connection, not only when the settings open',
      );
      expect(controller.loadBands, const LoadBands(retain: 60, trigger: 70));
    });

    test('the hooks are asked for at connection too', () async {
      helper.reply('describe_hooks', {
        'hooks': [
          {
            'vendor': 'codex',
            'state': 'ready',
            'config_path': '/Users/owner/.codex/hooks.json',
          },
        ],
      });

      final controller = await connected();

      expect(
        helper.requests.where((request) => request.type == 'describe_hooks'),
        isNotEmpty,
        reason: 'the helper he restarts may be the first that can answer',
      );
      expect(controller.knowsHooks, isTrue);
      expect(controller.hooks.single.state, HookInstallationState.ready);
    });

    group('the server beside the claude hook', () {
      /// What the helper says of its `saqlume-mcp` (task 455): nothing, as one
      /// from before says, unless a case gives it.
      var serverPlace = <String, Object?>{};
      setUp(() => serverPlace = {});

      Map<String, Object?> claudeWith(String mcp) => {
        ...serverPlace,
        'hooks': [
          {
            'vendor': 'claude',
            'state': 'ready',
            'config_path': '/Users/owner/.claude/settings.json',
            'mcp': mcp,
          },
          {
            'vendor': 'codex',
            'state': 'ready',
            'config_path': '/Users/owner/.codex/hooks.json',
            'mcp': 'installed',
          },
        ],
      };

      late List<List<String>> ran;
      late ProcessResult answer;

      Future<AppController> withClaude(String mcp, {int exitCode = 0}) async {
        ran = [];
        answer = ProcessResult(1, exitCode, '', '');
        helper.reply('describe_hooks', claudeWith(mcp));
        helper.reply('install_hook', const {'vendor': 'claude'});
        helper.reply('remove_hook', const {'vendor': 'claude'});
        final controller = AppController(
          client: HelperClient(
            transport: helper,
            delay: helper.waitBeforeReconnect,
          ),
          clock: () => DateTime.parse(fixedCapturedAt),
          claudeMcp: ClaudeMcpRegistration(
            claude: () async => '/Users/owner/.local/bin/claude',
            serverPath: '/srv/saqlume-mcp',
            environment: const {},
            home: '/Users/owner',
            run:
                (
                  executable,
                  arguments, {
                  workingDirectory,
                  environment,
                  includeParentEnvironment = true,
                }) async {
                  ran.add(arguments);
                  // What Claude's own file says once it has run.
                  if (answer.exitCode == 0) {
                    helper.reply(
                      'describe_hooks',
                      claudeWith(
                        arguments[1] == 'add-json' ? 'installed' : 'missing',
                      ),
                    );
                  }
                  return answer;
                },
          ),
        );
        addTearDown(controller.dispose);
        await controller.start();
        await pumpEventQueue();
        return controller;
      }

      test('installing adds the server through claude itself', () async {
        final controller = await withClaude('missing');

        await controller.installHook(AgentVendor.claude);

        expect(ran.single.take(2), ['mcp', 'add-json']);
        expect(controller.hooks.first.mcp, McpServerState.installed);
        expect(controller.operationError, isNull);

        await controller.removeHook(AgentVendor.claude);

        expect(ran.last.take(2), ['mcp', 'remove']);
        expect(controller.hooks.first.mcp, McpServerState.missing);
      });

      test('a helper from before gets the window\'s own path', () async {
        await (await withClaude('missing')).installHook(AgentVendor.claude);

        expect(jsonDecode(ran.single.last), {
          'type': 'stdio',
          'command': '/srv/saqlume-mcp',
        });
      });

      test('the server is added by the path the helper names', () async {
        // Set up under another XDG_DATA_HOME than the window sees.
        serverPlace = {'mcp_server': '/home/owner/alt/saqlume/bin/saqlume-mcp'};
        final controller = await withClaude('missing');

        await controller.installHook(AgentVendor.claude);

        expect(jsonDecode(ran.single.last), {
          'type': 'stdio',
          'command': '/home/owner/alt/saqlume/bin/saqlume-mcp',
        });
        expect(controller.hooks.first.mcp, McpServerState.installed);
        expect(controller.operationError, isNull);
      });

      test('with no server published none is added', () async {
        serverPlace = {'mcp_server': null};
        final controller = await withClaude('missing');

        await controller.installHook(AgentVendor.claude);

        expect(ran, isEmpty);
        expect(controller.operationError, isNull);
      });

      test('a server already there, or not ours, is not asked about', () async {
        for (final mcp in ['installed', 'conflict']) {
          final controller = await withClaude(mcp);

          await controller.installHook(AgentVendor.claude);
          if (mcp == 'conflict') {
            await controller.removeHook(AgentVendor.claude);
          }

          expect(ran, isEmpty, reason: mcp);
        }
      });

      test('the removal of Saqlume has claude forget the server', () async {
        final controller = await withClaude('installed');
        helper.reply('remove_integrations', const {});

        expect(await controller.removeIntegrations(), isTrue);

        expect(ran.single, ['mcp', 'remove', '--scope', 'user', 'saqlume']);
        expect(controller.helperLeftovers, isNull);
      });

      test('a server claude kept is said, and the removal goes on', () async {
        final controller = await withClaude('installed');
        helper.reply('remove_integrations', const {});
        answer = ProcessResult(1, 1, '', 'no\n');

        expect(await controller.removeIntegrations(), isTrue);

        expect(controller.operationError, isNull);
        expect(controller.helperLeftovers?.claudeServer, isTrue);
      });

      // Task 590: the list of a folder of settings of its own is another.
      test('a server claude kept in a folder of its own is said', () async {
        final controller = await withClaude('missing');
        helper.reply('describe_hooks', {
          'hooks': <Object?>[],
          'folders': [
            {
              'vendor': 'claude',
              'folder': '/Users/user/.claude-2',
              'state': 'ready',
              'reasons': <Object?>[],
              'config_path': '/Users/user/.claude-2/settings.json',
              'mcp': 'installed',
            },
          ],
        });
        helper.reply('remove_integrations', const {});
        answer = ProcessResult(1, 1, '', 'no\n');

        expect(await controller.removeIntegrations(), isTrue);

        expect(ran.single, ['mcp', 'remove', '--scope', 'user', 'saqlume']);
        expect(controller.helperLeftovers?.claudeServer, isTrue);
      });

      test('the removal asks nothing of a server not ours', () async {
        for (final mcp in ['missing', 'conflict']) {
          final controller = await withClaude(mcp);
          helper.reply('remove_integrations', const {});

          expect(await controller.removeIntegrations(), isTrue);

          expect(ran, isEmpty, reason: mcp);
          expect(controller.helperLeftovers, isNull, reason: mcp);
        }
      });

      // Task 624: a new installation's first session has the server without a
      // press.
      group('on a new installation', () {
        setUp(
          () => serverPlace = {
            'mcp_server': '/srv/published/saqlume-mcp',
            'claude_server_pending': true,
          },
        );

        test('is added at the connection, by the published path', () async {
          final controller = await withClaude('missing');

          expect(ran.single.take(2), ['mcp', 'add-json']);
          expect(jsonDecode(ran.single.last), {
            'type': 'stdio',
            'command': '/srv/published/saqlume-mcp',
          });
          expect(controller.hooks.first.mcp, McpServerState.installed);
        });

        test('is added once for two calls that come together', () async {
          final controller = await withClaude('missing');
          ran.clear();
          helper.reply('describe_hooks', claudeWith('missing'));
          await controller.refreshHooks();

          await Future.wait([
            controller.addPendingClaudeServer(),
            controller.addPendingClaudeServer(),
          ]);

          expect(ran, hasLength(1));
        });

        test('refused, says nothing and is tried by the next launch', () async {
          final controller = await withClaude('missing', exitCode: 1);
          expect(ran, hasLength(1));
          expect(controller.operationError, isNull);

          answer = ProcessResult(1, 0, '', '');
          await controller.addPendingClaudeServer();

          expect(ran, hasLength(2));
          expect(controller.hooks.first.mcp, McpServerState.installed);
        });

        // The review of task 624: the helper answers of the hooks only when
        // its first start has put them in, and the launch went without.
        test('a launch before the first word of the hooks waits', () async {
          helper.hold('describe_hooks');
          final controller = await withClaude('missing');
          var ready = false;
          final launch = controller.addPendingClaudeServer().then((_) {
            ready = true;
          });
          await pumpEventQueue();
          expect(ready, isFalse);
          expect(ran, isEmpty);

          helper.letGo('describe_hooks');
          await launch;

          expect(ran.single.take(2), ['mcp', 'add-json']);
          expect(controller.hooks.first.mcp, McpServerState.installed);
        });

        test('a helper that says nothing holds one launch, not long', () {
          fakeAsync((async) {
            helper.hold('describe_hooks');
            late AppController controller;
            unawaited(withClaude('missing').then((made) => controller = made));
            async.elapse(const Duration(seconds: 1));
            var launched = 0;
            void launch() => unawaited(
              controller.addPendingClaudeServer().then((_) {
                launched++;
              }),
            );

            launch();
            async.elapse(
              AppController.hooksWordLimit - const Duration(seconds: 1),
            );
            expect(launched, 0);
            async.elapse(const Duration(seconds: 1));
            expect(launched, 1);

            launch();
            async.flushMicrotasks();
            expect(launched, 2);
            expect(ran, isEmpty);
          });
        });

        test('is not added when the helper has none published', () async {
          serverPlace['mcp_server'] = null;
          await withClaude('missing');

          expect(ran, isEmpty);
        });
      });

      test('nothing is added where the helper does not ask for it', () async {
        final controller = await withClaude('missing');
        await controller.addPendingClaudeServer();

        expect(ran, isEmpty);
      });

      test('another vendor does not run claude', () async {
        final controller = await withClaude('missing');
        helper.reply('install_hook', const {'vendor': 'codex'});

        await controller.installHook(AgentVendor.codex);

        expect(ran, isEmpty);
      });

      test('what claude said when it refused is shown', () async {
        final controller = await withClaude('missing');
        answer = ProcessResult(1, 1, '', 'MCP server saqlume already exists\n');

        await controller.installHook(AgentVendor.claude);

        expect(
          controller.operationError,
          'Claude Code did not add the saqlume MCP server: '
          'MCP server saqlume already exists',
        );
      });
    });

    /// Codex will not run a hook it has never been shown, and the row that says
    /// so lives on a page the owner has no reason to open — least of all on the
    /// day he installs, which is the day it is true. So it is said out loud
    /// once, from the same answer the page reads.
    test('a hook the agent has not been shown is said out loud', () async {
      helper.reply('describe_hooks', {
        'hooks': [
          {
            'vendor': 'codex',
            'state': 'needsRepair',
            'reasons': ['hooksNotTrusted'],
            'config_path': '/Users/owner/.codex/hooks.json',
          },
        ],
      });

      await connected();

      final banner = _banners(host)
          .singleWhere((banner) => banner['id'] == 'hook-not-shown:codex');
      expect(banner['title'], 'Codex');
      expect(
        banner['body'],
        'The hook stands in the configuration and will not run until you open '
        '/hooks there and trust it',
      );
      expect(banner['tty'], isNull, reason: 'no session, no terminal to open');
      // A press goes where a press on the panel's row goes: the hooks card of
      // the settings, which names the hook and how to show it.
      expect(banner['section'], 'settings');
      expect(banner['anchor'], 'hooks');
    });

    test('a hook that has been shown says nothing', () async {
      helper.reply('describe_hooks', {
        'hooks': [
          {
            'vendor': 'codex',
            'state': 'ready',
            'config_path': '/Users/owner/.codex/hooks.json',
          },
        ],
      });

      await connected();

      expect(_banners(host), isEmpty);
    });

    /// The owner goes to Codex, trusts it, and comes back. Nothing here asks
    /// him to do it twice.
    test('a banner about a hook is taken back once it is shown', () async {
      helper.reply('describe_hooks', {
        'hooks': [
          {
            'vendor': 'codex',
            'state': 'needsRepair',
            'reasons': ['hooksNotTrusted'],
            'config_path': '/Users/owner/.codex/hooks.json',
          },
        ],
      });
      final controller = await connected();
      expect(_banners(host), hasLength(1));

      helper.reply('describe_hooks', {
        'hooks': [
          {
            'vendor': 'codex',
            'state': 'ready',
            'config_path': '/Users/owner/.codex/hooks.json',
          },
        ],
      });
      await controller.refreshHooks();

      expect(_withdrawn(host), contains('hook-not-shown:codex'));
    });

    /// The banner comes and goes before the owner has read it, so the hook
    /// stands with what is open until he has been to /hooks.
    test(
      'a hook the agent has not been shown stands with what is open',
      () async {
        helper.reply('describe_hooks', {
          'hooks': [
            {
              'vendor': 'codex',
              'state': 'needsRepair',
              'reasons': ['hooksNotTrusted'],
              'config_path': '/Users/owner/.codex/hooks.json',
            },
          ],
        });
        final controller = await connected();

        helper.publish(snapshotJson(agents: [agentSessionJson()]));
        await pumpEventQueue();

        expect(controller.unshownHooks, [AgentVendor.codex]);
        // A hook is the agents' business: a block wearing the machine's
        // colour stays green for it (task 54, 2026-12-03).
        expect(controller.machineAppearance, StatusAppearance.healthy);

        helper.publish(
          snapshotJson(incidents: [incidentJson(severity: 'critical')]),
        );
        await pumpEventQueue();
        expect(controller.unshownHooks, [AgentVendor.codex]);
        expect(controller.machineAppearance, StatusAppearance.critical);
      },
    );

    /// The answer that lifts it arrives on its own, between two snapshots: the
    /// owner trusts the hook, the configuration moves, the panel asks again.
    /// What is open is put right by that answer, not by whatever comes next.
    test(
      'and back once it has been shown, without waiting for a snapshot',
      () async {
        helper.reply('describe_hooks', {
          'hooks': [
            {
              'vendor': 'codex',
              'state': 'needsRepair',
              'reasons': ['hooksNotTrusted'],
              'config_path': '/Users/owner/.codex/hooks.json',
            },
          ],
        });
        final controller = await connected();
        helper.publish(snapshotJson(agents: [agentSessionJson()]));
        await pumpEventQueue();
        expect(controller.unshownHooks, [AgentVendor.codex]);

        helper.reply('describe_hooks', {
          'hooks': [
            {
              'vendor': 'codex',
              'state': 'ready',
              'config_path': '/Users/owner/.codex/hooks.json',
            },
          ],
        });
        await controller.refreshHooks();
        await pumpEventQueue();

        expect(controller.unshownHooks, isEmpty);
      },
    );

    /// The first launch writes Codex's hook on a machine without Codex, and
    /// the alert and banner about /hooks stood there for good: «Человек без
    /// Codex видит тревогу, с которой ничего не может сделать» (task 432,
    /// seen on a clean Fedora in the trial of task 114). They wait until
    /// Codex is seen: found where a session would start it, or a row of it
    /// in the panel, a grey one too.
    group('Codex not on the machine (task 432)', () {
      const unshown = {
        'hooks': [
          {
            'vendor': 'codex',
            'state': 'needsRepair',
            'reasons': ['hooksNotTrusted'],
            'config_path': '/Users/owner/.codex/hooks.json',
          },
        ],
      };
      const banner = 'hook-not-shown:codex';
      bool said(String id) => _banners(host).any((b) => b['id'] == id);

      setUp(() => helper.reply('describe_hooks', unshown));

      test('no alert and no banner while Codex is not found', () async {
        final controller = await connected(findCodex: () async => null);

        expect(controller.unshownHooks, isEmpty);
        expect(said(banner), isFalse);
      });

      test('both once the search finds it', () async {
        final controller = await connected(
          findCodex: () async => '/opt/homebrew/bin/codex',
        );

        expect(controller.unshownHooks, [AgentVendor.codex]);
        expect(said(banner), isTrue);
      });

      test('both once a row of Codex is in the panel', () async {
        final controller = await connected(findCodex: () async => null);
        expect(said(banner), isFalse);

        helper.publish(snapshotJson(agents: [agentSessionJson()]));
        await pumpEventQueue();

        expect(controller.unshownHooks, [AgentVendor.codex]);
        expect(said(banner), isTrue);
      });

      test(
        'a row gone grey still holds it, the last row gone does not',
        () async {
          var asked = 0;
          final controller = await connected(
            findCodex: () async {
              asked++;
              return null;
            },
          );
          helper.publish(snapshotJson(agents: [agentSessionJson()]));
          await pumpEventQueue();

          helper.publish(
            snapshotJson(unloadedSessions: [unloadedThreadJson()]),
          );
          await pumpEventQueue();
          expect(controller.unshownHooks, [AgentVendor.codex]);
          expect(_withdrawn(host), isNot(contains(banner)));

          final before = asked;
          helper.publish(snapshotJson());
          await pumpEventQueue();
          expect(controller.unshownHooks, isEmpty);
          expect(_withdrawn(host), contains(banner));
          expect(asked, before + 1, reason: 'asked again once no row is left');
        },
      );

      test('the repair still stands without Codex', () async {
        helper.reply('describe_hooks', {
          'hooks': [
            {
              'vendor': 'codex',
              'state': 'needsRepair',
              'reasons': ['hooksNotTrusted', 'bridgeStale'],
              'config_path': '/Users/owner/.codex/hooks.json',
            },
          ],
        });
        final controller = await connected(findCodex: () async => null);

        expect(controller.unshownHooks, isEmpty);
        expect(controller.hooksAwaitingRepair, [
          (vendor: AgentVendor.codex, folder: null),
        ]);
        expect(said('hooks-need-repair'), isTrue);
      });

      test('one search at a time, and again on the next answer', () async {
        var asked = 0;
        var answer = Completer<String?>();
        final controller = await connected(
          findCodex: () {
            asked++;
            return answer.future;
          },
        );
        await controller.refreshHooks();
        expect(asked, 1, reason: 'the first search is still going');

        answer.complete('/opt/homebrew/bin/codex');
        await pumpEventQueue();
        expect(controller.unshownHooks, [AgentVendor.codex]);

        answer = Completer<String?>()..complete(null);
        await controller.refreshHooks();
        await pumpEventQueue();
        expect(asked, 2);
        expect(controller.unshownHooks, isEmpty, reason: 'Codex went away');
        expect(_withdrawn(host), contains(banner));
      });

      test('a banner left from before a restart is not said again', () async {
        host.reply('deliveredNotifications', [banner]);
        final answer = Completer<String?>();
        final controller = await connected(findCodex: () => answer.future);
        expect(_withdrawn(host), isNot(contains(banner)));

        answer.complete('/opt/homebrew/bin/codex');
        await pumpEventQueue();

        expect(controller.unshownHooks, [AgentVendor.codex]);
        expect(said(banner), isFalse, reason: 'it stands in the centre');
        expect(_withdrawn(host), isNot(contains(banner)));
      });

      test('and is taken back once Codex is not found', () async {
        host.reply('deliveredNotifications', [banner]);
        final answer = Completer<String?>();
        await connected(findCodex: () => answer.future);

        answer.complete(null);
        await pumpEventQueue();

        expect(_withdrawn(host), contains(banner));
      });

      test('a snapshot before the first answer takes nothing back', () async {
        host.reply('deliveredNotifications', [banner]);
        helper.hold('describe_hooks');
        await connected(findCodex: () async => null);

        helper.publish(snapshotJson(agents: [agentSessionJson()]));
        await pumpEventQueue();

        expect(_withdrawn(host), isNot(contains(banner)));
      });
    });

    /// A hook that needs a press said so on one page only, and the owner asked
    /// on 2026-10-01 for it to be said where the unshown hook is: after an
    /// update the published bridge is older than the build, and nothing told
    /// him until he happened to open the settings. One banner for all of them:
    /// one press repairs the bridge for every agent.
    test('hooks that need repair are said out loud, once for all', () async {
      helper.reply('describe_hooks', _bridgeBehind(['codex', 'claude']));

      final controller = await connected();

      expect(controller.hooksAwaitingRepair, [
        (vendor: AgentVendor.codex, folder: null),
        (vendor: AgentVendor.claude, folder: null),
      ]);
      final banner = _banners(host).single;
      expect(banner['id'], 'hooks-need-repair');
      expect(banner['title'], 'Codex, Claude');
      expect(
        banner['body'],
        'Agent hooks need repair: press the wrench on the row in the panel, or '
        'Repair in Settings',
      );
      expect(banner['tty'], isNull);
      // The owner's word in TODO.md, 2026-11-13: the banner «не открыло
      // настройки с хуками». A press goes where the row's press goes.
      expect(banner['section'], 'settings');
      expect(banner['anchor'], 'hooks');
    });

    /// Trust is not something a press here lifts, and it has a banner and a
    /// row of its own.
    test('a hook that only awaits trust is not asked to be repaired', () async {
      helper.reply('describe_hooks', {
        'hooks': [
          {
            'vendor': 'codex',
            'state': 'needsRepair',
            'reasons': ['hooksNotTrusted'],
            'config_path': '/Users/owner/.codex/hooks.json',
          },
        ],
      });

      final controller = await connected();

      expect(controller.hooksAwaitingRepair, isEmpty);
      expect(_banners(host).single['id'], 'hook-not-shown:codex');
    });

    test('the banner about repair is taken back once repaired', () async {
      helper.reply('describe_hooks', _bridgeBehind(['codex']));
      final controller = await connected();
      expect(_banners(host), hasLength(1));

      helper.reply('describe_hooks', _bridgeBehind(const [], ready: ['codex']));
      await controller.refreshHooks();

      expect(_withdrawn(host), contains('hooks-need-repair'));
    });

    /// A window before a restart said it; this one has nothing to repair and
    /// takes it back.
    test(
      'a banner about repair left from before a restart is taken back',
      () async {
        host.reply('deliveredNotifications', ['hooks-need-repair']);
        helper.reply(
          'describe_hooks',
          _bridgeBehind(const [], ready: ['codex']),
        );

        await connected();

        expect(_withdrawn(host), contains('hooks-need-repair'));
        expect(_banners(host), isEmpty);
      },
    );

    test('hooks that need repair stand with what is open, and go', () async {
      helper.reply('describe_hooks', _bridgeBehind(['codex']));
      final controller = await connected();
      helper.publish(snapshotJson(agents: [agentSessionJson()]));
      await pumpEventQueue();
      expect(controller.hooksAwaitingRepair, isNotEmpty);

      helper.reply('describe_hooks', _bridgeBehind(const [], ready: ['codex']));
      await controller.refreshHooks();
      await pumpEventQueue();

      expect(controller.hooksAwaitingRepair, isEmpty);
    });

    /// Publishing the bridge writes every standing configuration again, so the
    /// first hook asked is usually the last; one that still needs a press
    /// after that answer is asked in its turn, and none is asked twice.
    test('one press repairs them, asking no hook twice', () async {
      helper.reply('describe_hooks', _bridgeBehind(['codex', 'claude']));
      final controller = await connected();

      helper.reply(
        'describe_hooks',
        _bridgeBehind(['claude'], ready: ['codex']),
      );
      await controller.repairHooks();

      expect(
        [
          for (final request in helper.requests)
            if (request.type == 'install_hook') request.payload['vendor'],
        ],
        ['codex', 'claude'],
      );
    });

    /// A session of the owner's runs with a folder of settings of its own,
    /// and saqlume's hooks are put there on their press alone (task 590).
    group('a folder of settings of its own', () {
      const work = '/Users/owner/.claude-work';
      const banner = 'hook-folder:claude:$work';
      List<Map<String, Object?>> settled() => [
        for (final request in helper.requests)
          if (request.type == 'settle_hook_folder') request.payload,
      ];
      setUp(
        () => helper.reply('settle_hook_folder', const <String, Object?>{}),
      );

      test('is said once, and the helper keeps that it was', () async {
        helper.reply('describe_hooks', _withFolder(work));
        final controller = await connected();

        final said = _banners(host).single;
        expect(said['id'], banner);
        expect(said['title'], 'Claude');
        expect(said['body'], contains(work));
        expect(said['section'], 'settings');
        expect(said['anchor'], 'hooks');
        expect(settled(), [
          {'vendor': 'claude', 'folder': work, 'as': 'told'},
        ]);

        await controller.refreshHooks();
        expect(_banners(host), hasLength(1));
      });

      test('told before stands among the alerts and says nothing', () async {
        helper.reply('describe_hooks', _withFolder(work, told: true));
        final controller = await connected();

        expect(controller.hookFoldersOffered.single.folder, work);
        expect(_banners(host), isEmpty);
        expect(settled(), isEmpty);
      });

      test('a banner the host refused is not kept as said', () async {
        host.fail('postNotification', PlatformException(code: 'denied'));
        helper.reply('describe_hooks', _withFolder(work));
        await connected();

        expect(settled(), isEmpty);
      });

      test('declined, it goes from the alerts at the press', () async {
        helper.reply('describe_hooks', _withFolder(work, told: true));
        final controller = await connected();
        helper.hold('settle_hook_folder');

        unawaited(
          controller.declineHookFolder(controller.hookFoldersOffered.single),
        );
        await pumpEventQueue();
        expect(controller.hookFoldersOffered, isEmpty);
        expect(settled().single['as'], 'declined');
        expect(controller.hookFolders, hasLength(1), reason: 'in Settings');
      });

      test('a refused × puts the row back', () async {
        helper.reply('describe_hooks', _withFolder(work, told: true));
        final controller = await connected();
        helper.refuse('settle_hook_folder', code: 'x', message: 'no');

        await controller.declineHookFolder(
          controller.hookFoldersOffered.single,
        );

        expect(controller.hookFoldersOffered, hasLength(1));
        expect(controller.operationError, isNotNull);
      });

      test('a press names the folder, and is under way for it alone', () async {
        helper.reply('describe_hooks', _withFolder(work, told: true));
        final controller = await connected();
        helper.hold('install_hook');

        unawaited(controller.installHook(AgentVendor.claude, folder: work));
        await pumpEventQueue();

        expect(
          controller.isInstallingHook(AgentVendor.claude, folder: work),
          isTrue,
        );
        expect(controller.isInstallingHook(AgentVendor.claude), isFalse);
        expect(
          helper.requests.lastWhere((r) => r.type == 'install_hook').payload,
          {'vendor': 'claude', 'folder': work},
        );
      });

      test('behind the build, it is repaired with the others', () async {
        helper.reply('describe_hooks', {
          'hooks': _bridgeBehind(['claude'])['hooks'],
          'folders': [
            {
              'vendor': 'claude',
              'folder': work,
              'state': 'needsRepair',
              'reasons': ['bridgeStale'],
              'config_path': '$work/settings.json',
            },
          ],
        });
        final controller = await connected();
        expect(_banners(host).single['title'], 'Claude', reason: 'named once');

        await controller.repairHooks();

        expect(
          [
            for (final request in helper.requests)
              if (request.type == 'install_hook') request.payload['folder'],
          ],
          [null, work],
        );
      });
    });

    /// The answer this page is drawn from used to be asked for only at a
    /// connection, at the opening of the page, and after a button of its own.
    /// An application left up for a week meets none of those, so a hook that
    /// stopped running in the meantime — a handler the agent has not been shown
    /// — went unsaid until something else happened to ask.
    test(
      'the hooks are asked for again when the configuration has moved',
      () async {
        helper.reply('describe_hooks', {
          'hooks': [
            {
              'vendor': 'codex',
              'state': 'ready',
              'config_path': '/Users/owner/.codex/hooks.json',
            },
          ],
        });
        await connected();
        int asked() => helper.requests
            .where((request) => request.type == 'describe_hooks')
            .length;
        helper.publish(snapshotJson(hookConfigurationStamp: 'one'));
        await pumpEventQueue();
        final afterFirstMove = asked();

        helper.publish(snapshotJson(hookConfigurationStamp: 'two'));
        await pumpEventQueue();

        expect(asked(), greaterThan(afterFirstMove));
      },
    );

    test(
      'a configuration that has not moved is not asked about again',
      () async {
        helper.reply('describe_hooks', {
          'hooks': [
            {
              'vendor': 'codex',
              'state': 'ready',
              'config_path': '/Users/owner/.codex/hooks.json',
            },
          ],
        });
        await connected();
        int asked() => helper.requests
            .where((request) => request.type == 'describe_hooks')
            .length;
        helper.publish(snapshotJson(hookConfigurationStamp: 'one'));
        await pumpEventQueue();
        final settled = asked();

        helper.publish(snapshotJson(hookConfigurationStamp: 'one'));
        await pumpEventQueue();
        helper.publish(snapshotJson(hookConfigurationStamp: 'one'));
        await pumpEventQueue();

        expect(
          asked(),
          settled,
          reason: 'the expensive answer is asked for once',
        );
      },
    );

    test('are the medium band until then', () async {
      final controller = await connected();

      expect(controller.loadBands, LoadBands.fallback);
      expect(LoadBands.fallback, const LoadBands(retain: 75, trigger: 85));
    });
  });

  /// The host watches which terminal the owner is looking at; this engine only
  /// relays it, and the helper is what knows the session shown there.
  group('the terminal the owner is looking at', () {
    List<Object?> reported() => helper.requests
        .where((request) => request.type == 'set_owner_terminal')
        .map((request) => request.payload['tty'])
        .toList();

    test('is named to the helper, and so is looking away', () async {
      final controller = await connected();

      await controller.reportOwnerTerminal('ttys041');
      await controller.reportOwnerTerminal(null);

      expect(reported(), ['ttys041', null]);
    });

    test('is asked of the host once when the dashboard comes up', () async {
      host.reply('ownerTerminal', 'ttys041');

      await connected();

      expect(reported(), ['ttys041']);
      expect(
        host.calls.where((call) => call.method == 'ownerTerminal'),
        hasLength(1),
      );
    });

    /// A restarted helper has not been told; the window that knows says it
    /// again. Looking at nothing is not said again — that is what a helper
    /// starts out believing.
    test('is said again after a reconnection', () async {
      final controller = await connected();
      await controller.reportOwnerTerminal('ttys041');

      await helper.breakConnection();
      await pumpEventQueue();
      helper.acceptsConnections = true;
      helper.allowReconnect();
      await pumpEventQueue();

      expect(controller.isConnected, isTrue);
      expect(reported(), ['ttys041', 'ttys041']);
    });

    test('the engine that does not speak to the host relays nothing', () async {
      final quiet = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => DateTime.parse(fixedCapturedAt),
        speaksToHost: false,
      );
      addTearDown(quiet.dispose);
      await quiet.start();
      await pumpEventQueue();

      await quiet.reportOwnerTerminal('ttys041');

      expect(reported(), isEmpty);
      expect(
        host.calls.where((call) => call.method == 'ownerTerminal'),
        isEmpty,
      );
    });
  });

  /// The channel that finds windows lives on the dashboard's engine only. Asked
  /// from the panel's, it answers that there is no such plugin, the refusal
  /// reads as «no window found», and the fallback opens a section on an engine
  /// that shows none — a click that does nothing at all, visibly.
  test(
    'the engine that does not speak to the host does not ask it for a window',
    () async {
      host.reply('activateTerminal', 'activated');
      final quiet = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => DateTime.parse(fixedCapturedAt),
        speaksToHost: false,
      );
      addTearDown(quiet.dispose);
      await quiet.start();
      await pumpEventQueue();
      quiet.openSection(DashboardSection.settings);

      await quiet.activateSession(
        AgentSession.fromJson(agentSessionJson(tty: 'ttys041')),
      );

      expect(
        host.calls.where((call) => call.method == 'activateTerminal'),
        isEmpty,
      );
      expect(quiet.section, DashboardSection.settings);
    },
  );

  /// One click to the session's window, and nothing else: the host either
  /// brings it forward or it does not, and a session with no terminal is not
  /// asked about at all. Nothing opens in place of the window.
  group('a click that opens the session window', () {
    test(
      'asks the host for the terminal and stays where it is when it worked',
      () async {
        host.reply('activateTerminal', 'activated');
        final controller = await connected();

        await controller.activateSession(
          AgentSession.fromJson(agentSessionJson(tty: 'ttys041')),
        );

        final call = host.calls.lastWhere(
          (call) => call.method == 'activateTerminal',
        );
        expect(call.arguments, {'tty': 'ttys041'});
        expect(controller.section, DashboardSection.overview);
      },
    );

    /// A session started by another session has no terminal of its own, and its
    /// work goes on in the tab of the one that started it — measured on the live
    /// machine 2026-09-09, and the owner asked to be taken there rather than to
    /// a window. See
    /// `docs/records/2026-09-09-session-parent-navigation-design.md`.
    test(
      'asks for the terminal it was started from when it has none',
      () async {
        host.reply('activateTerminal', 'activated');
        final controller = await connected();

        await controller.activateSession(
          AgentSession.fromJson(agentSessionJson(ancestorTty: 'ttys006')),
        );

        final call = host.calls.lastWhere(
          (call) => call.method == 'activateTerminal',
        );
        expect(call.arguments, {'tty': 'ttys006'});
      },
    );

    /// Its own first: the second name answers «where to go when there is none of
    /// its own», never «instead of its own».
    test('prefers its own terminal to the one above it', () async {
      host.reply('activateTerminal', 'activated');
      final controller = await connected();

      await controller.activateSession(
        AgentSession.fromJson(
          agentSessionJson(tty: 'ttys041', ancestorTty: 'ttys006'),
        ),
      );

      final call = host.calls.lastWhere(
        (call) => call.method == 'activateTerminal',
      );
      expect(call.arguments, {'tty': 'ttys041'});
    });

    /// The window the press was for could not be brought forward, and nothing
    /// takes its place: the dashboard is not where he was going — the owner's
    /// word 2026-09-12, about this case and the one below it alike.
    test('opens nothing when the host found no window', () async {
      host.reply('activateTerminal', 'no_surface');
      final controller = await connected();
      controller.openSection(DashboardSection.settings);

      await controller.activateSession(
        AgentSession.fromJson(agentSessionJson(tty: 'ttys041')),
      );

      expect(
        host.calls
            .lastWhere((call) => call.method == 'activateTerminal')
            .arguments,
        {'tty': 'ttys041'},
      );
      expect(controller.section, DashboardSection.settings);
    });

    /// A session with no terminal has nowhere for the click to take him, and
    /// the host is not asked. The section he is on stays the one he chose.
    test('opens nothing at all for a session with no terminal', () async {
      final controller = await connected();
      controller.openSection(DashboardSection.settings);

      await controller.activateSession(
        AgentSession.fromJson(agentSessionJson()),
      );

      expect(
        host.calls.where((call) => call.method == 'activateTerminal'),
        isEmpty,
      );
      expect(controller.section, DashboardSection.settings);
    });
  });

  /// The age on screen is a clock, and a clock that stopped is worse than none:
  /// it said «just now» over numbers eight hours old, because nothing in the
  /// window ticks by itself and the helper had stopped publishing.
  test(
    'the age of stale data goes on counting while the helper is away',
    () async {
      var now = DateTime.parse(fixedCapturedAt);
      void Function()? beat;
      final controller = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => now,
        ticker: (period, tick) {
          beat = tick;
          return () => beat = null;
        },
      );
      addTearDown(controller.dispose);
      await controller.start();
      await pumpEventQueue();
      helper.publish(snapshotJson());
      await pumpEventQueue();
      expect(
        beat,
        isNull,
        reason: 'a helper that answers needs no clock of ours',
      );

      await helper.breakConnection();
      await pumpEventQueue();
      var beats = 0;
      controller.addListener(() => beats += 1);

      now = now.add(const Duration(minutes: 5));
      beat!();

      expect(controller.isStale, isTrue);
      expect(beats, 1);
      expect(controller.snapshotAge, const Duration(minutes: 5));
    },
  );

  test('stops on an incompatible helper instead of reconnecting', () async {
    final controller = controllerAt(DateTime.parse(fixedCapturedAt));
    helper.refuse(
      'hello',
      code: 'unsupported_protocol_version',
      message: 'The helper speaks protocol version 7.',
    );

    await controller.start();
    await pumpEventQueue();

    expect(controller.operationError, isNotNull);
    expect(helper.connectCount, 1);
  });
}

/// What the helper says about the hooks after a rebuild left the published
/// bridge behind: [behind] need a press, [ready] do not.
Map<String, Object?> _bridgeBehind(
  List<String> behind, {
  List<String> ready = const [],
}) => {
  'hooks': [
    for (final vendor in behind)
      {
        'vendor': vendor,
        'state': 'needsRepair',
        'reasons': ['bridgeStale'],
        'config_path': '/Users/owner/.$vendor/hooks.json',
      },
    for (final vendor in ready)
      {
        'vendor': vendor,
        'state': 'ready',
        'config_path': '/Users/owner/.$vendor/hooks.json',
      },
  ],
};

/// Claude Code's hooks in place, and a session run with [folder], where none
/// of saqlume's stand.
Map<String, Object?> _withFolder(String folder, {bool told = false}) => {
  ..._bridgeBehind(const [], ready: ['claude']),
  'folders': [
    {
      'vendor': 'claude',
      'folder': folder,
      'state': 'absent',
      'config_path': '$folder/settings.json',
      'told': told,
      'declined': false,
    },
  ],
};

List<Map<Object?, Object?>> _menuWords(FakeNativeHost host) => host.calls
    .where((call) => call.method == 'setMenuWords')
    .map((call) => call.arguments as Map<Object?, Object?>)
    .toList();

List<Map<Object?, Object?>> _banners(FakeNativeHost host) => host.calls
    .where((call) => call.method == 'postNotification')
    .map((call) => call.arguments as Map<Object?, Object?>)
    .toList();

List<Object?> _withdrawn(FakeNativeHost host) => host.calls
    .where((call) => call.method == 'withdrawNotification')
    .map((call) => (call.arguments as Map)['id'])
    .toList();
