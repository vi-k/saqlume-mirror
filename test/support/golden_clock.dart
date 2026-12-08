import 'package:flutter_test/flutter_test.dart';

/// The zone the golden pictures are taken in.
///
/// A chart hangs its grid and its clock labels on local midnight — by design,
/// so the owner reads round times on his own clock whatever the zone — and that
/// makes every picture with a chart in it a picture of a time zone. The owner's
/// Mac stands at +05 and a runner at UTC, and five hours is not a whole number
/// of the three-hour steps the dashboard labels with: the whole grid and every
/// label moved two hours sideways, and the five overview goldens were red on
/// the runner every night from 2026-09-03. The panel was green by luck, its
/// labels being half an hour apart, which five hours divides.
///
/// So the pictures are taken at UTC and the test run is told so — `TZ=UTC` in
/// `scripts/check.sh` and in the CI job. This says it out loud rather than
/// leaving the next reader a pixel percentage: a run in another zone stops
/// here, with the reason, instead of failing as a picture that does not match.
void goldensNeedUTC() {
  setUpAll(() {
    expect(
      DateTime.now().timeZoneOffset,
      Duration.zero,
      reason:
          'the golden pictures carry a chart, a chart hangs its grid on local '
          'midnight, and so the pictures are taken at UTC. Run them with '
          'TZ=UTC — scripts/check.sh and the CI job both do.',
    );
  });
}
