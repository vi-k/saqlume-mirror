import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/console/session_heading.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/model/sign_style.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/launch/launch_controller.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';
import 'package:saqlume/window/window_settings.dart';
import 'package:saqlume/window/window_settings_sync.dart';

import '../support/fake_helper.dart';
import '../support/fake_launch_store.dart';
import '../support/fake_native_host.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';

/// The window's settings and the settings file held together (task 561):
/// what is pressed is never lost, and what others change arrives.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final arranged = WindowLayout.initial.copyWith(arranged: true);

  late FakeHelper helper;
  late ListMemory memory;
  late FakeLaunchStore store;
  late List<String> notes;

  /// The settings file: what the helper has in force.
  late Map<String, Object?> file;

  setUp(() {
    FakeNativeHost();
    helper = FakeHelper();
    memory = ListMemory(arranged.encode());
    store = FakeLaunchStore();
    notes = [];
    file = jsonDecode(
      jsonEncode({
        for (final setting in WindowSetting.all)
          setting.key: setting.read((layout: arranged, pollLimits: true)),
      }),
    ) as Map<String, Object?>;
    helper
      ..replyBy('settle_window_settings', (payload) {
        for (final press in payload['owed']! as List) {
          file[(press as Map)['key'] as String] = press['value'];
        }
        return {
          'values': {...file},
        };
      })
      ..replyBy('change_setting', (payload) {
        file[payload['key']! as String] = payload['value'];
        return const {};
      });
  });

  List<Map<String, Object?>> asked(String type) => [
    for (final request in helper.requests)
      if (request.type == type) request.payload,
  ];

  Future<void> hears(Map<String, Object?>? settings) async {
    helper.publish(snapshotJson(windowSettings: settings));
    await pumpEventQueue();
  }

  /// The window as it comes up over [memory] and [store], and the helper it
  /// finds unless [alone].
  Future<
    ({AppController app, WindowController window, LaunchController launches})
  >
  open({bool alone = false}) async {
    final client = HelperClient(
      transport: helper,
      delay: helper.waitBeforeReconnect,
    );
    final app = AppController(client: client);
    addTearDown(app.dispose);
    final window = await WindowController.load(memory);
    final launches = LaunchController(
      store: store,
      home: '/Users/owner',
      listHome: () async => const [],
      owePollLimits: window.owePollLimits,
    );
    await launches.load();
    final sync = WindowSettingsSync(
      client: client,
      controller: app,
      window: window,
      launches: launches,
      note: notes.add,
    );
    addTearDown(sync.dispose);
    helper.acceptsConnections = !alone;
    await app.start();
    await pumpEventQueue();
    return (app: app, window: window, launches: launches);
  }

  test(
    'on a connection it says what it has and takes what is in force',
    () async {
      file['signs.style'] = 'cups';
      file['limits.check'] = false;
      final (:app, :window, :launches) = await open();

      final said = asked('settle_window_settings').single;
      expect((said['values']! as Map).keys.toSet(), file.keys.toSet());
      expect(said['owed'], isEmpty);
      expect(window.layout.signStyle, SignStyle.cups);
      expect(launches.memory.pollLimits, isFalse);
      expect(window.layout.settingsOwed, isEmpty);
      expect(app.isConnected, isTrue);
    },
  );

  test(
    'a press goes to the file at once and is owed until it is there',
    () async {
      final (app: _, :window, :launches) = await open();
      helper.hold('change_setting');
      window.setSignStyle(SignStyle.cups);
      launches.setPollLimits(false);
      await pumpEventQueue();
      expect(window.layout.settingsOwed.keys, {'signs.style', 'limits.check'});

      helper.letGo('change_setting');
      await pumpEventQueue();
      expect(asked('change_setting'), [
        {'key': 'signs.style', 'value': 'cups'},
        {'key': 'limits.check', 'value': false},
      ]);
      expect(window.layout.settingsOwed, isEmpty);
      expect(WindowLayout.decode(memory.stored)!.settingsOwed, isEmpty);
    },
  );

  test('pressed again while the first is on its way, both go', () async {
    final (app: _, :window, launches: _) = await open();
    helper.hold('change_setting');
    window.setSendDelay(Duration.zero);
    await pumpEventQueue();
    window.setSendDelay(const Duration(seconds: 2));
    await pumpEventQueue();
    expect(asked('change_setting'), hasLength(1), reason: 'one at a time');

    helper.letGo('change_setting');
    await pumpEventQueue();
    expect([for (final each in asked('change_setting')) each['value']], [0, 2]);
    expect(window.layout.sendDelay, const Duration(seconds: 2));
    expect(file['conversation.send_delay'], 2);
    expect(window.layout.settingsOwed, isEmpty);
  });

  test(
    'a change by a session or a hand in the file comes with a snapshot',
    () async {
      final (app: _, :window, :launches) = await open();
      final writes = memory.writes.length;
      await hears({...file});
      expect(memory.writes, hasLength(writes), reason: 'nothing changed');

      await hears({
        ...file,
        'signs.move': false,
        'console.font': 'Fira Code',
        'limits.check': false,
        'of_a_later_helper': 1,
        'console.weight': 'heavy',
      });
      expect(window.layout.signsMove, isFalse);
      expect(window.layout.consoleFont, 'Fira Code');
      expect(window.layout.consoleWeight, isNull);
      expect(launches.memory.pollLimits, isFalse);
      expect(asked('change_setting'), isEmpty, reason: 'nobody pressed');
      expect(window.layout.settingsOwed, isEmpty);
    },
  );

  /// The numbers nobody presses in the window (task 564).
  group('the window\'s values', () {
    Future<void> says(Map<String, Object?>? values) async {
      helper.publish(
        snapshotJson(windowSettings: {...file}, windowValues: values),
      );
      await pumpEventQueue();
    }

    test('come with a connection and with each snapshot', () async {
      helper.replyBy(
        'settle_window_settings',
        (_) => {
          'values': {...file},
          'window_values': {'pointer.tip_wait': 100},
        },
      );
      final (app: _, :window, launches: _) = await open();
      expect(window.layout.values[WindowNumber.tipWait], 100);

      await says({'window.left_least': 400});
      expect(window.layout.values[WindowNumber.tipWait], 600);
      expect(window.layout.leftWidth, 400);

      // A helper of before them: the window keeps what it knew.
      await says(null);
      expect(window.layout.values[WindowNumber.leftLeast], 400);

      await says({});
      expect(window.layout.values[WindowNumber.leftLeast], 220);
      expect(asked('change_setting'), isEmpty);
    });

    test('are kept with no helper, and told only as they change', () async {
      final (app: _, :window, launches: _) = await open();
      var told = 0, laid = 0;
      window.values.addListener(() => told += 1);
      window.addListener(() => laid += 1);
      await says({'pointer.tip_wait': 100});
      await says({'pointer.tip_wait': 100});
      expect((told, laid), (1, 1));
      final again = await open(alone: true);
      expect(again.window.values.value[WindowNumber.tipWait], 100);
    });
  });

  test('a snapshot does not take back a press', () async {
    final (app: _, :window, launches: _) = await open();
    final before = {...file};
    await hears(before);
    helper.hold('change_setting');
    window.setSignStyle(SignStyle.cups);
    await hears(before);
    expect(window.layout.signStyle, SignStyle.cups, reason: 'still owed');

    helper.letGo('change_setting');
    await pumpEventQueue();
    // Written, and the last snapshot is of before: any other change of the
    // window must not lay it again.
    window.setTrackerWaitingOnly(!window.layout.trackerWaitingOnly);
    await pumpEventQueue();
    expect(window.layout.signStyle, SignStyle.cups);
  });

  test(
    'pressed with no helper, it is written when one comes, over a restart',
    () async {
      final alone = await open(alone: true);
      alone.window.setSessionHeading(
        alone.window.layout.sessionHeading.withItem(StatusBarItem.heat, false),
      );
      alone.launches.setPollLimits(false);
      await pumpEventQueue();
      expect(helper.requests, isEmpty);

      final again = await open();
      final owed = asked('settle_window_settings').single['owed']! as List;
      expect(
        {for (final press in owed) (press as Map)['key']},
        {'status_bar.right', 'limits.check'},
      );
      expect(owed, everyElement(containsPair('at_ms', isA<int>())));
      expect((file['status_bar.right']! as List).last, '-heat');
      expect(file['limits.check'], isFalse);
      expect(again.window.layout.settingsOwed, isEmpty);
      expect(again.launches.memory.pollLimits, isFalse);
    },
  );

  test('pressed while the two settle, it is not taken back', () async {
    helper.hold('settle_window_settings');
    final (app: _, :window, launches: _) = await open();
    window.setSignStyle(SignStyle.cups);
    await pumpEventQueue();
    helper.letGo('settle_window_settings');
    await pumpEventQueue();
    expect(window.layout.signStyle, SignStyle.cups);
    expect(asked('change_setting').single, {
      'key': 'signs.style',
      'value': 'cups',
    });
    expect(window.layout.settingsOwed, isEmpty);
  });

  test('a new connection settles anew', () async {
    final (:app, :window, launches: _) = await open();
    await helper.breakConnection();
    await pumpEventQueue();
    expect(app.isConnected, isFalse);
    window.setSignStyle(SignStyle.cups);
    file['signs.move'] = false;
    helper
      ..acceptsConnections = true
      ..allowReconnect();
    await pumpEventQueue();
    expect(asked('settle_window_settings'), hasLength(2));
    expect(file['signs.style'], 'cups');
    expect(window.layout.signsMove, isFalse);
  });

  /// A helper of before knows no such request: the window lives by its copy.
  test('beside a helper of before nothing is sent and nothing lost', () async {
    helper.refuse(
      'settle_window_settings',
      code: 'unknown_request',
      message: 'LITERAL',
    );
    final (app: _, :window, launches: _) = await open();
    window.setSignStyle(SignStyle.cups);
    await hears(null);
    expect(asked('settle_window_settings'), hasLength(1));
    expect(asked('change_setting'), isEmpty);
    expect(window.layout.settingsOwed.keys, ['signs.style']);
    expect(notes, isEmpty);
  });

  /// What an unread memory gives is nobody's choice, and is not moved.
  test('a memory that could not be read says only what is pressed', () async {
    for (final layout in [true, false]) {
      helper.requests.clear();
      memory = ListMemory(arranged.encode())..refuses = layout;
      store = FakeLaunchStore()..throws = !layout;
      final (app: _, :window, launches: _) = await open();
      // Nothing of an arrangement either: the first snapshot gives it.
      window.seedFrom(const Settings(sleepMode: SleepMode.agentsOnly));
      await pumpEventQueue();
      final said = asked('settle_window_settings').single;
      expect(said.containsKey('values'), isFalse, reason: 'layout: $layout');
    }
  });

  /// The rows of the charts of a panel of before 0.5.0 lie at the helper: they
  /// would be moved as the defaults they are not.
  test('a layout nobody arranged waits for the first snapshot', () async {
    memory = ListMemory();
    final (:app, :window, launches: _) = await open();
    expect(asked('settle_window_settings'), isEmpty);

    helper.publish(
      snapshotJson(
        settings: {
          ...settingsJson(),
          'compact_blocks': [
            {
              'id': 'charts2',
              'shown': true,
              'charts': {'left': 'memory', 'right': null},
            },
          ],
        },
      ),
    );
    await pumpEventQueue();
    window.seedFrom(app.settings);
    await pumpEventQueue();
    final values = asked('settle_window_settings').single['values']! as Map;
    expect(values['charts.rows'], contains('2 memory none'));
  });

  testWidgets('a file that is not written is tried again in a minute', (
    tester,
  ) async {
    late WindowController window;
    await tester.runAsync(() async {
      window = (await open()).window;
      await pumpEventQueue();
    });
    fakeAsync((async) {
      helper.refuse(
        'change_setting',
        code: 'setting_not_written',
        message: 'LITERAL',
      );
      helper.refuse(
        'settle_window_settings',
        code: 'setting_not_written',
        message: 'LITERAL',
      );
      window.setSignStyle(SignStyle.cups);
      async.flushMicrotasks();
      window.setSignStyle(SignStyle.robots);
      window.setSignStyle(SignStyle.cups);
      async.elapse(const Duration(seconds: 59));
      expect(asked('change_setting'), hasLength(1));
      expect(asked('settle_window_settings'), hasLength(1));
      async.elapse(const Duration(seconds: 1));
      expect(asked('settle_window_settings'), hasLength(2));
      async.elapse(const Duration(minutes: 1));
      expect(asked('settle_window_settings'), hasLength(3));
      expect(notes, ['window settings not written: setting_not_written']);
      expect(window.layout.signStyle, SignStyle.cups, reason: 'it works here');

      helper
        ..stopRefusing('change_setting')
        ..stopRefusing('settle_window_settings');
      async.elapse(const Duration(minutes: 1));
      expect(file['signs.style'], 'cups');
      expect(window.layout.settingsOwed, isEmpty);
      async.elapse(const Duration(minutes: 5));
      expect(asked('settle_window_settings'), hasLength(4));
    });
  });
}
