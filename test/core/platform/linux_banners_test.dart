import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/platform/linux_banners.dart';

/// Plasma's notification server as the stand measured it (task 112): a
/// number for each new banner, the same for one shown in place of another,
/// and that number too for a `replaces` it does not know.
class _Server implements BannerServer {
  String? name = ':1.20';
  int _next = 40;
  final shown =
      <
        ({
          int replaces,
          String title,
          String body,
          bool quiet,
          bool stays,
          List<String> actions,
        })
      >[];
  final closedNumbers = <int>[];

  @override
  Future<int> notify({
    required int replaces,
    required String title,
    required String body,
    required List<String> actions,
    required bool quiet,
    required bool stays,
  }) async {
    shown.add((
      replaces: replaces,
      title: title,
      body: body,
      quiet: quiet,
      stays: stays,
      actions: actions,
    ));
    return replaces > 0 ? replaces : ++_next;
  }

  @override
  Future<void> close(int number) async => closedNumbers.add(number);

  @override
  Future<String?> owner() async => name;
}

/// The places of [press] as lists: records compare their maps by identity.
List<Object?>? _places(BannerPress? press) => press == null
    ? null
    : [
        for (final (method, arguments) in press.places) [method, arguments],
      ];

void main() {
  late Directory folder;
  late File file;
  late _Server server;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('banners');
    file = File('${folder.path}/window/banners.json');
    server = _Server();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  LinuxBanners banners() => LinuxBanners(server: server, file: file);

  test(
    'a banner posted again under its id stands in place of the first',
    () async {
      final centre = banners();
      await centre.post(id: 'session-1@t', title: 'kj', body: 'waits for you');
      await centre.post(
        id: 'session-1@t',
        title: 'kj',
        body: 'turn broke off',
        quiet: true,
      );
      expect(server.shown.map((shown) => shown.replaces), [0, 41]);
      expect(server.shown.last.quiet, isTrue);
      expect(await centre.delivered(), ['session-1@t']);
    },
  );

  test('a banner taken back is closed by its number, once', () async {
    final centre = banners();
    await centre.post(id: 'a', title: 't', body: 'b');
    await centre.withdraw('a');
    await centre.withdraw('a');
    await centre.withdraw('never');
    expect(server.closedNumbers, [41]);
    expect(await centre.delivered(), isEmpty);
  });

  test('a server that restarted under the window gets no number of the '
      'one before: another program\'s banner is neither closed nor '
      'overwritten', () async {
    final centre = banners();
    await centre.post(id: 'a', title: 't', body: 'b');
    await centre.post(id: 'b', title: 't', body: 'b');
    // plasmashell restarted: a new name, and its 41 is another program's.
    server.name = ':1.90';

    await centre.withdraw('a');
    await centre.post(id: 'b', title: 't', body: 'again');

    expect(server.closedNumbers, isEmpty);
    expect(server.shown.last.replaces, 0);
    expect(await centre.delivered(), ['b']);
    await centre.written;
    final kept = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    expect(kept['server'], ':1.90');
  });

  test('the server closing a number of another program changes nothing, '
      'its own one is forgotten', () async {
    final centre = banners();
    await centre.post(id: 'a', title: 't', body: 'b');
    centre.closed(7);
    expect(await centre.delivered(), ['a']);
    centre.closed(41);
    expect(await centre.delivered(), isEmpty);
    expect(centre.pressed(41, 'default'), isNull);
  });

  test('a press goes to the places in the order of the Mac, the overview '
      'last', () async {
    final centre = banners();
    await centre.post(
      id: 'a',
      title: 't',
      body: 'b',
      tty: 'pts/3',
      job: 'job-1',
      session: 'row-1',
      item: 'tracker:/p#7',
      section: 'settings',
      anchor: 'hooks',
    );
    await centre.post(id: 'b', title: 't', body: 'b', section: 'settings');
    await centre.post(id: 'c', title: 't', body: 'b');
    final press = centre.pressed(41, 'default');
    expect((press?.id, press?.button), ('a', null));
    expect(_places(press), [
      [
        'showConsole',
        {'tty': 'pts/3'},
      ],
      [
        'openConsole',
        {'job': 'job-1'},
      ],
      [
        'openSession',
        {'session': 'row-1'},
      ],
      [
        'openItem',
        {'item': 'tracker:/p#7'},
      ],
      [
        'openSection',
        {'section': 'settings', 'anchor': 'hooks'},
      ],
      [
        'openSection',
        {'section': 'overview'},
      ],
    ]);
    expect(_places(centre.pressed(42, 'default')), [
      [
        'openSection',
        {'section': 'settings'},
      ],
      [
        'openSection',
        {'section': 'overview'},
      ],
    ]);
    expect(_places(centre.pressed(43, 'default')), [
      [
        'openSection',
        {'section': 'overview'},
      ],
    ]);
  });

  test('a button is pressed by its id, and goes with the banner', () async {
    final centre = banners();
    await centre.post(
      id: 'periodic:x@back 1',
      title: 't',
      body: 'b',
      buttons: const [
        (id: 'lower', title: 'Lower'),
        (id: 'pause', title: 'Pause'),
      ],
    );
    expect(server.shown.single.actions, ['lower', 'Lower', 'pause', 'Pause']);
    expect(centre.pressed(41, 'pause'), (
      id: 'periodic:x@back 1',
      button: 'pause',
      places: const <(String, Map<String, Object?>)>[],
    ));
  });

  test('a window started again shows its banners again, quietly and under '
      'their numbers, with their places', () async {
    final before = banners();
    await before.post(
      id: 'a',
      title: 'kj',
      body: 'waits',
      tty: 'pts/3',
      buttons: const [(id: 'pause', title: 'Pause')],
    );
    await before.post(id: 'b', title: 'x', body: 'y');
    await before.withdraw('b');
    await before.written;
    server.shown.clear();

    final after = banners();
    expect(await after.delivered(), ['a']);
    final shown = server.shown.single;
    expect((shown.replaces, shown.title, shown.quiet), (41, 'kj', true));
    expect(shown.actions, ['pause', 'Pause']);
    expect(_places(after.pressed(41, 'default'))?.first, [
      'showConsole',
      {'tty': 'pts/3'},
    ]);
  });

  test('a window started under another server forgets the numbers of the '
      'old one', () async {
    final before = banners();
    await before.post(id: 'a', title: 'kj', body: 'waits');
    await before.written;
    server
      ..shown.clear()
      ..name = ':1.99';
    final after = banners();
    expect(await after.delivered(), isEmpty);
    expect(server.shown, isEmpty);
    await after.written;
    final kept = jsonDecode(file.readAsStringSync());
    expect(kept, {'server': ':1.99', 'banners': <String, Object?>{}});
  });

  test('a file of another shape is no banners', () async {
    file
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '{"server": ":1.20", "banners": {"a": {"number": 0}}}',
      );
    expect(await banners().delivered(), isEmpty);
    file.writeAsStringSync('not json');
    expect(await banners().delivered(), isEmpty);
  });
}
