import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/native/native_control.dart' show ConsentPanelText;
import 'package:saqlume/core/platform/linux_banners.dart';
import 'package:saqlume/core/platform/linux_consent_banner.dart';

/// Plasma's notification server, numbering the banners from 41. It answers
/// a moment later, as the bus does.
class _Server implements BannerServer {
  int _next = 40;
  var refuses = false;
  var asked = 0;
  final shown = <({int replaces, String body, bool quiet, bool stays})>[];
  final up = <int>{};

  @override
  Future<int> notify({
    required int replaces,
    required String title,
    required String body,
    required List<String> actions,
    required bool quiet,
    required bool stays,
  }) async {
    asked++;
    await Future<void>.delayed(Duration.zero);
    if (refuses) throw StateError('no server');
    shown.add((replaces: replaces, body: body, quiet: quiet, stays: stays));
    final number = replaces > 0 ? replaces : ++_next;
    up.add(number);
    return number;
  }

  @override
  Future<void> close(int number) async => up.remove(number);

  @override
  Future<String?> owner() async => ':1.20';
}

ConsentPanelText _ask(String key, {String? waiting}) => ConsentPanelText(
  sessionId: key,
  title: 'The session $key asks',
  command: 'command of $key',
  reason: '',
  waiting: waiting,
  remember: null,
  deny: 'Deny',
  tooltip: '',
  tooLong: '',
);

/// Task 573: the request of a session while the window is out of sight.
void main() {
  late Directory folder;
  late _Server server;
  late LinuxBanners banners;
  late LinuxConsentBanner consent;

  LinuxBanners centre() =>
      LinuxBanners(server: server, file: File('${folder.path}/banners.json'));

  setUp(() {
    folder = Directory.systemTemp.createTempSync('consent-banner');
    server = _Server();
    banners = centre();
    consent = LinuxConsentBanner(
      banners,
      retryAfter: const Duration(milliseconds: 20),
    );
  });
  tearDown(() async {
    await banners.written;
    folder.deleteSync(recursive: true);
  });

  test('comes up when the window goes out of sight, stays, and goes when the '
      'window is back', () async {
    consent.tell(_ask('a'));
    await consent.settled;
    expect(server.shown, isEmpty, reason: 'the plaque is in sight');

    consent.inSight = false;
    await consent.settled;
    expect(server.shown.single, (
      replaces: 0,
      body: 'command of a',
      quiet: false,
      stays: true,
    ));

    consent.inSight = true;
    await consent.settled;
    expect(server.up, isEmpty);
  });

  test('goes with the request, even one answered before the server said the '
      "banner's number", () async {
    consent
      ..inSight = false
      ..tell(_ask('a'));
    // The banner is on its way, its number not said yet.
    while (server.asked == 0) {
      await Future<void>.value();
    }
    consent.tell(null);
    await consent.settled;
    expect(server.shown, hasLength(1));
    expect(server.up, isEmpty);
  });

  test('the next request takes the place of the one answered', () async {
    consent
      ..inSight = false
      ..tell(_ask('a', waiting: '1 more'));
    await consent.settled;
    consent.tell(_ask('b'));
    await consent.settled;
    expect(server.shown.map((shown) => (shown.replaces, shown.body)), [
      (0, 'command of a\n1 more'),
      (41, 'command of b'),
    ]);
    expect(server.shown.last.quiet, isFalse, reason: 'another request');
    expect(server.up, {41});
  });

  test('one the owner closed does not come up again for the same request '
      'until he was back at the window, and then without a sound', () async {
    consent
      ..inSight = false
      ..tell(_ask('a'));
    await consent.settled;
    banners.closed(41);
    server.up.clear();

    // Another request joined the line behind it.
    consent.tell(_ask('a', waiting: '1 more'));
    await consent.settled;
    expect(server.up, isEmpty);

    consent.inSight = true;
    await consent.settled;
    consent.inSight = false;
    await consent.settled;
    expect(server.up, hasLength(1));
    expect(server.shown.last.quiet, isTrue);
  });

  test('a request the server refused comes up once it answers again, though '
      'nothing changed', () async {
    server.refuses = true;
    consent
      ..inSight = false
      ..tell(_ask('a'));
    await consent.settled;
    server.refuses = false;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await consent.settled;
    expect(server.up, hasLength(1));
    expect(server.shown, hasLength(1));
  });

  test('one the server would not replace goes with the request', () async {
    consent
      ..inSight = false
      ..tell(_ask('a'));
    await consent.settled;
    server.refuses = true;
    consent.tell(_ask('a', waiting: '1 more'));
    await consent.settled;
    consent.tell(null);
    await consent.settled;
    expect(server.up, isEmpty);
  });

  test('the next picture a session asks for sounds again', () async {
    consent
      ..inSight = false
      ..tell(_ask('capture:session:a'));
    await consent.settled;
    // He comes to the window, answers and hides it again.
    consent.inSight = true;
    await consent.settled;
    consent.tell(null);
    consent.inSight = false;
    consent.tell(_ask('capture:session:a'));
    await consent.settled;
    expect(server.shown.map((shown) => shown.quiet), [false, false]);
  });

  test('a press leads to the request, and the window started again takes the '
      'banner away', () async {
    consent
      ..inSight = false
      ..tell(_ask('setting:7'));
    await consent.settled;
    final (method, arguments) = banners.pressed(41, 'default')!.places.first;
    expect(method, 'openConsentSession');
    expect(arguments, {'sessionId': 'setting:7'});
    await banners.written;

    banners = centre();
    expect(await banners.delivered(), isEmpty);
    expect(server.up, isEmpty);
  });

  test("a banner's body goes to the server as markup", () {
    expect(
      RunnerBannerServer.markupOf('List<String> && x'),
      'List&lt;String&gt; &amp;&amp; x',
    );
  });
}
