import 'dart:io';
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_layout.dart';

import '../test/support/fake_console_pty.dart';
import '../test/support/fake_helper.dart';
import '../test/support/fake_native_host.dart';
import '../test/support/snapshot_fixtures.dart';
import '../test/support/window_app.dart';
import 'icon_catalog_test.dart' show materialFonts;

/// The pictures of the window on saqlume's site: the window itself over made-up
/// projects, in both languages and both themes.
///
/// `SITE_PICTURES=<folder> TZ=UTC flutter test tool/site_pictures_test.dart`
/// writes `<picture>-<language>-<theme>.png`, two pixels a point. It needs a
/// Mac: the text is in its fonts.
void main() {
  final out = Platform.environment['SITE_PICTURES'];

  setUpAll(() async {
    if (out == null) return;
    Future<void> load(List<String> names, String file) async {
      final bytes = ByteData.sublistView(File(file).readAsBytesSync());
      for (final name in names) {
        await (FontLoader(name)..addFont(Future.value(bytes))).load();
      }
    }

    const fonts = '/System/Library/Fonts';
    await load([
      '.AppleSystemUIFont',
      'CupertinoSystemText',
      'CupertinoSystemDisplay',
      'Roboto',
      '.SF NS',
    ], '$fonts/SFNS.ttf');
    await load([
      'Menlo',
      'monospace',
      '.AppleSystemUIFontMonospaced',
      'SF Mono',
      '.SF NS Mono',
    ], '$fonts/SFNSMono.ttf');
    await load([
      'Apple Symbols',
      'Zapf Dingbats',
      'Noto Sans Symbols',
      'Apple Color Emoji',
    ], '$fonts/Apple Symbols.ttf');
    await load([
      'MaterialIcons',
    ], '${materialFonts().path}/MaterialIcons-Regular.otf');
  });

  for (final words in [_english, _russian]) {
    for (final theme in ['light', 'dark']) {
      testWidgets(
        'the site in ${words.language}, $theme',
        (tester) => _draw(tester, words, theme, out!),
        skip: out == null,
        variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      );
    }
  }
}

/// All that is said in the pictures and is not the window's own.
typedef _Words = ({
  String language,
  String dismiss,
  List<String> stages,
  List<String> kinds,
  String theme,
  String hourly,
  String wind,
  String refund,
  String checkout,
  String search,
  String rain,
  String widget,
  String city,
  String request,
  String found,
  String question,
  String screen,
});

const _g = '\x1b[32m';
const _d = '\x1b[2m';
const _b = '\x1b[1m';
const _z = '\x1b[0m';

const _Words _english = (
  language: 'en',
  dismiss: 'Dismiss',
  stages: ['Requirements', 'Design', 'Build', 'Review', 'Verify', 'Acceptance'],
  kinds: ['feature', 'bug'],
  theme: 'Dark theme',
  hourly: 'Hourly forecast',
  wind: 'Wrong wind units',
  refund: 'Refund endpoint',
  checkout: 'Slow checkout query',
  search: 'Search in the docs',
  rain: 'Rain alerts',
  widget: 'Widget for the home screen',
  city: 'City search forgets the last city',
  request:
      'The app is too bright at night. Add a dark theme that follows the '
      'system setting.',
  found:
      'The colours are written in 41 places. I will move them into one '
      'palette with a light and a dark side, so no screen changes its look '
      'by accident.',
  question:
      'question 1 by Dark theme: Does the map turn dark too?\n'
      'option: Leave it light\n'
      'option: Make it dark\n'
      'recommend: 1: Dark tiles load slower.\n\n'
      'Dark tiles cost one more request per screen.',
  screen:
      '''
$_d> Add a dark theme. Follow the system setting.$_z

● I read how the colours are set today: 41 of them are
  written right in the widgets, so a theme has nothing
  to switch.

$_g●$_z ${_b}Read$_z(lib/ui/colors.dart)
$_g●$_z ${_b}Search$_z(pattern: "Color(0x", path: "lib")
  └  Found 41 lines in 17 files
$_g●$_z ${_b}Write$_z(docs/dark-theme.md)
  └  Wrote 64 lines

● The design is ready:

  1. One palette with a light and a dark side.
  2. The 41 colours move into it, no look changes.
  3. The app follows the system; the switch in the
     settings stays for those who want their own.

  Does the map stay light in the dark theme? Tiles in
  dark cost one more request per screen.
''',
);

const _Words _russian = (
  language: 'ru',
  dismiss: 'Скрыть',
  stages: [
    'Требования',
    'Проектирование',
    'Реализация',
    'Ревью',
    'Проверка',
    'Приёмка',
  ],
  kinds: ['новое', 'ошибка'],
  theme: 'Тёмная тема',
  hourly: 'Прогноз по часам',
  wind: 'Не те единицы ветра',
  refund: 'Возврат денег',
  checkout: 'Медленный запрос корзины',
  search: 'Поиск по документации',
  rain: 'Предупреждения о дожде',
  widget: 'Виджет для домашнего экрана',
  city: 'Поиск забывает последний город',
  request:
      'Ночью приложение слишком яркое. Добавь тёмную тему, пусть она следует '
      'за настройкой системы.',
  found:
      'Цвета записаны в 41 месте. Перенесу их в одну палитру со светлой '
      'и тёмной стороной, чтобы ни один экран не изменился случайно.',
  question:
      'question 1 by Тёмная тема: Карта тоже темнеет?\n'
      'option: Оставить светлой\n'
      'option: Сделать тёмной\n'
      'recommend: 1: Тёмные плитки грузятся дольше.\n\n'
      'Тёмные плитки — это ещё один запрос на каждый экран.',
  screen:
      '''
$_d> Добавь тёмную тему. Следуй за настройкой системы.$_z

● Посмотрел, как цвета заданы сейчас: 41 из них записан
  прямо в виджетах, и переключать теме нечего.

$_g●$_z ${_b}Read$_z(lib/ui/colors.dart)
$_g●$_z ${_b}Search$_z(pattern: "Color(0x", path: "lib")
  └  Found 41 lines in 17 files
$_g●$_z ${_b}Write$_z(docs/dark-theme.md)
  └  Wrote 64 lines

● Проектное решение готово:

  1. Одна палитра со светлой и тёмной стороной.
  2. 41 цвет переезжает в неё, вид не меняется.
  3. Приложение следует за системой, а переключатель
     в настройках остаётся для тех, кто хочет сам.

  Карта в тёмной теме остаётся светлой? Тёмные плитки —
  это ещё один запрос на каждый экран.
''',
);

Future<void> _draw(
  WidgetTester tester,
  _Words words,
  String theme,
  String out,
) async {
  final helper = FakeHelper();
  FakeNativeHost()
    ..reply('helperStatus', 'enabled')
    ..reply('mainAppLoginStatus', 'enabled')
    ..reply('setMenuWords', null);
  final world = FakeConsoleWorld();
  addTearDown(world.cleanUp);
  final room = Directory.systemTemp.createTempSync('site');
  addTearDown(() => room.deleteSync(recursive: true));
  // Projects of one folder stand under its name in the panel.
  String at(String project) => '${room.path}/code/$project';
  for (final project in ['weather-app', 'shop-api', 'docs-site']) {
    Directory('${at(project)}/.saqlume/tracker').createSync(recursive: true);
  }

  final now = DateTime.parse(fixedCapturedAt);
  Map<String, Object?> agent(
    int id,
    String vendor,
    String state,
    String project,
    String name,
    int minutes, {
    double cpu = 0.02,
  }) {
    final since = now.subtract(Duration(minutes: minutes)).toIso8601String();
    return agentSessionJson(
      id: '$id',
      vendor: vendor,
      state: state,
      cwdBasename: project,
      cwd: at(project),
      project: at(project),
      name: name,
      conversationId: 'conv-$id',
      jobId: vendor == 'claude' ? 'aaaa$id$id$id$id' : null,
      threadId: vendor == 'codex'
          ? '01a163dc-9f7e-7c63-b187-b82275ddc24$id'
          : null,
      cpuCores: cpu,
      startedAt: now.subtract(const Duration(hours: 1)).toIso8601String(),
      waitingSince: state.startsWith('waiting') ? since : null,
      workingSince: state == 'working' ? since : null,
      stateSince: since,
    );
  }

  const keys = [
    'requirements',
    'design',
    'build',
    'review',
    'verify',
    'acceptance',
  ];
  const gates = {'requirements', 'design', 'acceptance'};
  final cycle = [
    for (final (index, key) in keys.indexed)
      {
        'id': key,
        'name': words.stages[index],
        'gate': gates.contains(key),
        if (gates.contains(key)) 'accept': words.stages[index],
      },
  ];
  Map<String, Object?> item(
    int number,
    String title, {
    String status = 'open',
    String? stage,
    int? session,
    bool bug = false,
  }) => {
    'number': number,
    'folder': number == 12 ? '12-dark-theme' : '$number-task',
    'is_epic': false,
    'epic': null,
    'title': title,
    'status': status,
    'order': number * 1024,
    'created': '2026-08-20T10:00:00+00:00',
    'closed': null,
    if (session != null) 'session': 'claude conv-$session',
    'stage': ?stage,
    'type': bug ? 'bug' : 'feature',
    'mode': 'interactive',
    'marked': true,
    if (stage != null) 'entered': keys.sublist(0, keys.indexOf(stage) + 1),
  };
  final shown = item(
    12,
    words.theme,
    status: 'review',
    stage: 'design',
    session: 1,
  );
  helper
    ..reply('tracker_list', {
      'project': at('weather-app'),
      'exists': true,
      'revision': 1,
      'git': 'ok',
      'aliases': <String, Object?>{},
      'notes': null,
      'workflow': {
        'origin': 'standard',
        'cycles': {
          'task': cycle,
          'epic': cycle,
          'release': [cycle.first, cycle.last],
        },
        'types': [
          for (final (index, key) in ['feature', 'bug'].indexed)
            {
              'key': key,
              'name': words.kinds[index],
              'colour': index == 0 ? 'green' : 'red',
              'origin': 'standard',
              'offered': true,
              'cycle': cycle,
            },
        ],
        'releases': true,
        'default_type': 'feature',
      },
      'items': [
        shown,
        item(14, words.hourly, status: 'working', stage: 'build', session: 4),
        item(
          9,
          words.wind,
          status: 'working',
          stage: 'verify',
          session: 6,
          bug: true,
        ),
        item(15, words.rain),
        item(16, words.widget),
        item(17, words.city, bug: true),
      ],
    })
    ..reply('tracker_task', {
      'item': {
        ...shown,
        'entries': 3,
        'wait_since': 2,
        'offers': [
          {'number': 1, 'state': 'ask'},
        ],
      },
      'folder': '${at('weather-app')}/.saqlume/tracker/12-dark-theme',
      'body': words.request,
      'entries': [
        {
          'at': '2026-08-20 10:05',
          'author': 'claude conv-1',
          'text': words.found,
        },
        {'at': '2026-08-20 10:12', 'author': 'note', 'text': words.question},
      ],
      'files': <Object?>[],
    });
  final snapshot = {
    ...snapshotJson(
      settings: settingsJson(language: words.language, theme: theme),
      host: hostSampleJson(cpuPercent: 38),
      agents: [
        agent(1, 'claude', 'waitingInput', 'weather-app', words.theme, 3),
        agent(4, 'claude', 'working', 'weather-app', words.hourly, 5, cpu: 0.4),
        agent(6, 'claude', 'working', 'weather-app', words.wind, 11, cpu: 1.2),
        agent(2, 'codex', 'waitingPermission', 'shop-api', words.refund, 12),
        agent(3, 'claude', 'working', 'shop-api', words.checkout, 19, cpu: 0.7),
        agent(5, 'codex', 'working', 'docs-site', words.search, 28, cpu: 0.3),
      ],
    ),
    'trackers': [
      {'project': at('weather-app'), 'revision': 1},
    ],
  };

  await withClock(Clock.fixed(now), () async {
    final opened = await openWindow(
      tester,
      helper,
      size: const Size(1280, 540),
      world: world,
      now: now,
      initialTheme: theme == 'dark' ? AppTheme.dark : AppTheme.light,
      showBuildMoments: false,
      // Lets the middle be narrow enough for a phone's picture.
      layout: WindowLayout.initial.withValues(
        const WindowValues({'window.centre_least': 380}),
      ),
      snapshot: snapshot,
    );
    world.brightness = theme == 'dark' ? Brightness.dark : Brightness.light;
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      final notice = find.text(words.dismiss);
      if (notice.evaluate().isEmpty) return;
      await tester.tap(notice.first);
      await tester.pump(const Duration(milliseconds: 300));
    }

    /// The part [crop] of the window, in its pixels, or all of it.
    Future<void> shoot(String name, [Rect? crop]) => tester.runAsync(() async {
      final box = tester.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first,
      );
      final whole = await box.toImage(pixelRatio: 2);
      final part =
          crop ??
          Rect.fromLTWH(0, 0, whole.width.toDouble(), whole.height.toDouble());
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImage(whole, -part.topLeft, Paint());
      final image = await recorder.endRecording().toImage(
        part.width.round(),
        part.height.round(),
      );
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$out/$name-${words.language}-$theme.png')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });

    await settle();
    await tester.tap(find.text(words.theme).first);
    await settle();
    final rule = '$_d${'─' * 78}$_z';
    final lines = words.screen.trimRight().split('\n');
    world.ptys.last.say(
      '\x1b[?2004h\x1b[2J\x1b[H'
      '${[...lines, '', rule, '> ', rule].join('\r\n')}'
      // Into the prompt, between the two rules.
      '\x1b[${lines.length + 3};3H',
    );
    opened.window.openTab(PanelTab.tracker);
    await settle();
    await shoot('window');
    await shoot('agents', const Rect.fromLTWH(0, 0, 600, 520));

    opened.window.openFileTab(
      'job:aaaa1111',
      trackerTabPath(at('weather-app'), const TrackerNumber(12)),
    );
    await settle();
    await shoot('task', const Rect.fromLTWH(602, 0, 1886, 1036));
    // For a phone: the same task in a window as narrow, to be read there.
    final wide = tester.view.physicalSize;
    tester.view.physicalSize =
        const Size(602, 740) * tester.view.devicePixelRatio;
    await settle();
    await shoot('phone', const Rect.fromLTWH(442, 0, 758, 1436));
    tester.view.physicalSize = wide;
    await settle();

    opened.controller.showMadeUpCharts(true);
    opened.window.openTab(PanelTab.health);
    await settle();
    await shoot('charts', const Rect.fromLTWH(1891, 96, 596, 272));
  });
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 2));
}
