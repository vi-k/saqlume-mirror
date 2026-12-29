import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeTheme;
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/device_lease.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/shared/dialogs/device_shutdown_dialog.dart';

import '../support/fake_helper.dart';
import '../support/snapshot_fixtures.dart';

/// The question before a simulator or an emulator is turned off (task 606):
/// whose it is, what runs, who is next — as it stands while the question is
/// open, and the lease it named is the one that goes to the helper.
void main() {
  Map<String, Object?> lease(String who, {String taken = 't1', String? next}) =>
      {
        'device': 'S',
        'platform': 'ios',
        'title': 'iPhone 17',
        'holder': {
          'kind': 'session',
          'vendor': 'claude',
          'name': who,
          'row_id': who,
          'live': true,
        },
        'until': '2026-08-20T01:00:00Z',
        'apps': <Object?>[],
        'taken_at': taken,
        'waiting': [
          if (next != null)
            {
              'holder': {
                'kind': 'session',
                'vendor': 'claude',
                'name': next,
                'live': true,
              },
              'since': '2026-08-20T00:00:00Z',
              'until': '2026-08-20T02:00:00Z',
            },
        ],
      };
  Map<String, Object?> snapshot(List<Object?> leases) => {
    ...snapshotJson(),
    'device_leases': leases,
  };

  testWidgets('it follows the lease, and answers with the one it named', (
    tester,
  ) async {
    final helper = FakeHelper();
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.utc(2026, 8, 20),
      speaksToHost: false,
    );
    addTearDown(controller.dispose);
    await controller.start();
    helper.publish(snapshot([lease('hb#103', next: 'hb#105')]));
    await tester.pump();
    final answers = <({DeviceLease? lease})?>[];
    var on = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeTheme,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('ru'),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answers.add(
              await askDeviceShutDown(
                context,
                controller,
                device: 'S',
                name: 'симулятор iPhone 17',
                runsOf: (session) => switch (session) {
                  'hb#103' => ['сборка', 'тесты'],
                  'hb#105' => ['сборка'],
                  _ => const [],
                },
                isOn: () => on,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<void> open() =>
        withClock(Clock.fixed(DateTime.utc(2026, 8, 20)), () async {
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
        });
    await open();
    expect(find.text('Выключить симулятор iPhone 17?'), findsOneWidget);
    expect(find.textContaining('держит hb#103 до'), findsOneWidget);
    // Which device a run is on is not known, so all of them are named.
    expect(
      find.text(
        'У hb#103 сейчас идут прогоны, может быть, на этом устройстве: '
        'сборка, тесты.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('получит hb#105'), findsOneWidget);

    helper.publish(snapshot([lease('hb#105', taken: 't2')]));
    await tester.pumpAndSettle();
    expect(find.textContaining('держит hb#105 до'), findsOneWidget);
    expect(
      find.text(
        'У hb#105 сейчас идёт прогон, может быть, на этом устройстве: сборка.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('shut-down-confirm')));
    await tester.pumpAndSettle();
    expect(answers.single?.lease?.takenAt, 't2');

    // Gone meanwhile: nothing left to agree to.
    helper.publish(snapshot(const []));
    await tester.pumpAndSettle();
    await open();
    expect(find.textContaining('Ни одна сессия'), findsOneWidget);
    on = false;
    helper.publish(snapshot([lease('hb#105', taken: 't3')]));
    await tester.pumpAndSettle();
    expect(find.text('Оно уже не работает.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('shut-down-confirm')));
    await tester.pumpAndSettle();
    expect(answers, hasLength(1));
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(answers.last, isNull);
  });
}
