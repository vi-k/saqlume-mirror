import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/console/console_view.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/shared/window_measure.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/cut_text.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

/// The window drawn by the owner's font size and density, both changed while
/// it is open (task 565).
void main() {
  setUp(
    () => FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null),
  );

  Map<String, Object?> snap() => snapshotJson(
    agents: [
      for (final (index, name) in ['One', 'Two', 'Three'].indexed)
        agentSessionJson(
          id: 's$index',
          name: name,
          state: 'working',
          cwd: '/Users/owner/dev/notes',
          cwdBasename: 'notes',
          jobId: index == 0 ? '975e0f1b' : null,
          pid: 4000 + index,
        ),
    ],
    incidents: [incidentJson(ruleId: 'memory_pressure')],
    topConsumers: [topConsumerJson(programName: 'dart', cpuCores: 2.4)],
  );

  Rect of(WidgetTester tester, String text) =>
      tester.getRect(find.text(text).first);

  testWidgets('the sides grow with the words, the console stays as it was, '
      'and 13 brings back every point', (tester) async {
    final helper = FakeHelper()
      ..reply('query_host_series', hostSeriesJson(buckets: const []));
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snap(),
      signsMayMove: false,
    );
    List<Rect> places() => [
      for (final text in ['One', 'Three', 'Two', 'dart']) of(tester, text),
      tester.getRect(find.byType(ConsoleView)),
    ];
    final usual = places();
    final step = usual[2].top - usual[1].top;
    expect(step, 20);

    // The panels' own theme is put under the window's.
    List<bool> iconsGrow() => [
      for (final text in ['One', 'dart'])
        IconTheme.of(tester.element(find.text(text).first)).applyTextScaling ??
            false,
    ];
    expect(iconsGrow(), [false, false]);

    Future<List<Rect>> by(Map<String, Object?> said) async {
      opened.window.takeSettings(
        (layout) => layout.withValues(WindowValues.fromJson(said)!),
      );
      await tester.pumpAndSettle();
      return places();
    }

    final large = await by({'window.font_size': 18});
    expect(large[2].top - large[1].top, 27, reason: '18 points as 25, and 2');
    expect(large[1].height, greaterThan(usual[1].height));
    expect(large.last.width, usual.last.width, reason: 'the sides are as wide');
    expect(large.last.height, lessThan(usual.last.height));
    expect(iconsGrow(), [true, true]);

    final tight = await by({'window.density': 'tight'});
    expect(tight[2].top - tight[1].top, 18);
    expect(tight[1].size, usual[1].size, reason: 'the words are the same');
    expect(tight.last, usual.last);

    final roomy = await by({'window.density': 'roomy'});
    expect(roomy[2].top - roomy[1].top, 24);

    expect(await by({'window.font_size': 13}), usual);
    expect(iconsGrow(), [false, false]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final (said, name) in [
    ({'window.font_size': 11}, '11 points'),
    ({'window.font_size': 18}, '18 points'),
    ({'window.font_size': 18, 'window.density': 'tight'}, '18, tight'),
    ({'window.density': 'roomy'}, 'roomy'),
  ]) {
    for (final page in DashboardSection.values) {
      testWidgets('no line of ${page.name} is cut or runs over at $name', (
        tester,
      ) async {
        final helper = FakeHelper()
          ..reply('query_host_series', hostSeriesJson(buckets: const []));
        final opened = await openWindow(
          tester,
          helper,
          layout: WindowLayout.initial.withValues(WindowValues.fromJson(said)!),
          snapshot: snap(),
          signsMayMove: false,
        );
        opened.controller.openSection(page);
        await tester.pumpAndSettle();
        expect(
          WindowMeasure.of(tester.element(find.text('One').first)),
          isNot(const WindowMeasure(system: TextScaler.noScaling)),
          reason: 'the case draws by the values it names',
        );
        expect(cutTexts(tester), isEmpty);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }
  }
}
