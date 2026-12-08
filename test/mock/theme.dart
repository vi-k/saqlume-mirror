import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/core/ipc/helper_client.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/panel_app.dart';
import '../support/snapshot_fixtures.dart';

/// The three surfaces in one theme, as pictures.
///
/// A generator, not a test: it asserts nothing and `flutter test` does not
/// collect it, because the name does not end in `_test`. Run it by name:
///
/// ```sh
/// flutter test test/mock/theme.dart
/// ```
///
/// It writes `build/theme-mock/*.png`. The golden images pin the light theme on
/// purpose — they are read as a judgement of the layout — so the dark one had
/// nowhere to be looked at, which is the whole reason this exists. The theme is
/// taken from the settings in the snapshot below, so the same file draws the
/// light one by changing that word.
void main() {
  final outputDirectory = Directory(
    Platform.environment['THEME_MOCK_OUT'] ?? 'build/theme-mock',
  );
  final theme = Platform.environment['THEME_MOCK_THEME'] ?? 'dark';

  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'enabled')
      ..reply('setMenuWords', null)
      ..reply('madeUpCharts', true);
  });

  /// A real typeface, because the picture is looked at rather than compared.
  var fontLoaded = false;
  Future<void> loadTheFont() async {
    if (fontLoaded) return;
    final file = File('/System/Library/Fonts/Supplemental/Arial.ttf');
    if (!file.existsSync()) return;
    final bytes = file.readAsBytesSync();
    // Under the names the framework's own default resolves to, not under a name
    // of ours: the windows build their themes themselves and ask for no family,
    // so a family called «mock» would never be looked up and every glyph would
    // come out as a filled box.
    for (final family in const [
      'FlutterTest',
      'Ahem',
      'Roboto',
      '.SF Pro Text',
      '.AppleSystemUIFont',
    ]) {
      await (FontLoader(family)
            ..addFont(Future.value(ByteData.view(bytes.buffer))))
          .load();
    }
    fontLoaded = true;
  }

  Map<String, Object?> snapshot() => snapshotJson(
    settings: settingsJson(language: 'ru', theme: theme),
    host: hostSampleJson(cpuPercent: 46.2, memoryPressure: 'warning'),
    agents: [
      agentSessionJson(),
      agentSessionJson(
        id: 'session-2',
        vendor: 'claude',
        state: 'waitingInput',
        cwdBasename: 'notes',
      ),
      agentSessionJson(
        id: 'session-3',
        vendor: 'codex',
        state: 'idleInferred',
        cwdBasename: 'tez-taxi',
      ),
    ],
    incidents: [
      incidentJson(
        ruleId: 'host_cpu_sustained',
        severity: 'critical',
        message: 'Host CPU is 91% of the machine.',
      ),
    ],
    topConsumers: [
      topConsumerJson(
        programName: 'WindowServer',
        cpuCores: 0.45,
        origin: 'system',
      ),
      topConsumerJson(programName: 'dart', cpuCores: 0.34),
      topConsumerJson(programName: 'node', cpuCores: 0.15),
    ],
  );

  AppController controllerFor(WidgetTester tester, {required bool speaks}) {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      chartSpan: speaks ? const Duration(hours: 24) : const Duration(hours: 1),
      speaksToHost: speaks,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  Future<void> capture(WidgetTester tester, String name) async {
    await tester.pumpAndSettle();
    final boundary =
        tester.firstRenderObject(find.byKey(const Key('surface')))
            as RenderRepaintBoundary;
    final file = File('${outputDirectory.path}/$name-$theme.png');
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      outputDirectory.createSync(recursive: true);
      file.writeAsBytesSync(bytes!.buffer.asUint8List());
    });
    // ignore: avoid_print
    print('wrote ${file.absolute.path}');
  }

  Future<void> open(WidgetTester tester, Size size, Widget app) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await loadTheFont();
    await tester.pumpWidget(RepaintBoundary(key: const Key('surface'), child: app));
    await tester.pumpAndSettle();
    helper.publish(snapshot());
    await tester.pumpAndSettle();
  }

  testWidgets('the panel', (tester) async {
    final controller = controllerFor(tester, speaks: false);
    await open(
      tester,
      const Size(280, 620),
      PanelApp(controller: controller, madeUpCharts: true),
    );
    await capture(tester, 'panel');
  });

  testWidgets('the overview', (tester) async {
    final controller = controllerFor(tester, speaks: false);
    await open(
      tester,
      const Size(1000, 1200),
      CentreApp(controller: controller),
    );
    controller.showMadeUpCharts(true);
    await capture(tester, 'overview');
  });

  testWidgets('the agents', (tester) async {
    final controller = controllerFor(tester, speaks: false);
    await open(
      tester,
      const Size(1000, 700),
      CentreApp(controller: controller),
    );
    await tester.tap(find.text('Агенты').first);
    await capture(tester, 'agents');
  });

  testWidgets('the settings', (tester) async {
    final controller = controllerFor(tester, speaks: false);
    // Tall enough for all five groups: the page is what the group headings were
    // added for, and a picture cut off at the third of them shows nothing about
    // whether they group anything.
    await open(
      tester,
      const Size(1000, 2600),
      CentreApp(controller: controller),
    );
    controller.openSection(DashboardSection.settings);
    await capture(tester, 'settings');
  });
}
