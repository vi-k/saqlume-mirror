import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/tracker/tracker_bar.dart';
import 'package:saqlume/tracker/tracker_model.dart';

void main() {
  /// Speech presses a mode as a pointer does: a segment that says it is a
  /// button can be pressed by VoiceOver too (the review of task 271).
  testWidgets('a mode that can be chosen is pressed by speech too', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    TrackerMode? picked;
    late String label;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Builder(
            builder: (context) {
              label = AppLocalizations.of(context)!.trackerWorkOnItsOwn;
              return Center(
                child: TrackerModeToggle(
                  mode: TrackerMode.interactive,
                  look: TrackerBarLook.of(
                    Theme.of(context),
                    const SectionPaint(
                      hue: SectionHue.grey,
                      step: 0,
                      byOwner: false,
                    ),
                  ),
                  keyPrefix: 'bar',
                  onChoose: (mode) => picked = mode,
                ),
              );
            },
          ),
        ),
      ),
    );
    final button = find.semantics.byLabel(label);
    expect(
      button.evaluate().single,
      isSemantics(isButton: true, hasTapAction: true),
    );
    tester.semantics.tap(button);
    await tester.pump();
    expect(picked, TrackerMode.auto);
    semantics.dispose();
  });
}
