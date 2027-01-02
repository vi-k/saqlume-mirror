// Draws `docs/icons.png`, the picture of `docs/icons.md`: every sign of the
// app's own hand by its name, the panel's other drawings, and any glyph of
// Material the app wears again. Not a golden: its names are in a real font,
// and a real font is drawn differently from one machine to the next. Run it
// whenever a sign is added or redrawn:
//
//   flutter test tool/icon_catalog_test.dart
//
// `test/docs/icon_catalog_test.dart` fails when the catalog does not name a
// sign or a glyph the app has; the picture is this file's to keep.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/console/drawer_line.dart' show drawerLineColours;
import 'package:saqlume/console/picker_check.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/host_sample.dart' show ThermalLevel;
import 'package:saqlume/core/model/sign_style.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';
import 'package:saqlume/panel/blocks/platform_mark.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/blocks/vendor_mark.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/project/review_answer.dart' show ReviewSign;
import 'package:saqlume/tracker/review_mark.dart' show reviewSignColour;
import 'package:saqlume/tracker/tracker_grid.dart';
import 'package:saqlume/tracker/tracker_model.dart' show TrackerTypeKey;
import 'package:saqlume/tracker/tracker_row_parts.dart'
    show trackerRoutineColour, trackerTypeColour;
import 'package:saqlume/window/heat_sign.dart';
import 'package:saqlume/window/status_bar.dart' show heatColour, statusBarQuiet;

/// The glyphs of Material the app wears, by the name the catalog gives them:
/// the signs of the right panel's tab buttons, `tabSign`. A glyph taken in
/// goes here and into the last section of `docs/icons.md`.
const materialGlyphs = <(String, IconData)>[
  ('Explorer', Icons.folder_copy_outlined),
  ('Здоровье', Icons.monitor_heart_outlined),
  ('Source Control', Icons.call_split),
  ('Трекер', Icons.checklist),
  ('Сценарии', Icons.play_circle_outline),
  ('Очереди', Icons.format_list_numbered),
  ('Изменения', Icons.difference_outlined),
  ('Другая копия', Icons.warning_amber_rounded),
  ('Скрыть', Icons.close),
  ('Перейти', Icons.arrow_forward),
  ('Предыдущее', Icons.keyboard_arrow_up),
  ('Следующее', Icons.keyboard_arrow_down),
  ('Фильтр по имени', Icons.search),
  ('Развернуть на всю высоту', Icons.open_in_full),
  ('Вернуть остальные блоки', Icons.close_fullscreen),
  ('Свернуть папки', Icons.unfold_less),
  ('Свёрнута', Icons.chevron_right),
  ('Раскрыта', Icons.expand_more),
  ('Папка', Icons.folder_outlined),
  ('Открытая папка', Icons.folder_open_outlined),
  ('Markdown', Icons.article_outlined),
  ('Картинка', Icons.image_outlined),
  ('Код', Icons.code),
  ('Текст', Icons.notes),
  ('Файл', Icons.insert_drive_file_outlined),
  ('Новая сессия', Icons.add),
  ('Короткое имя', Icons.edit_outlined),
  ('Тип по умолчанию', Icons.star_outline),
  ('Показать папку', Icons.folder_open),
  ('Репозиторий в вебе', Icons.public),
  ('Ошибка шапки', Icons.error_outline),
  ('Отказ helper', Icons.info_outline),
  ('Выпуск', Icons.rocket_launch_outlined),
  ('Текущий тип', Icons.check),
  ('Время запуска', Icons.schedule),
  ('Дата запуска', Icons.calendar_today),
  ('Изменения задачи', Icons.difference_outlined),
  ('Комментарии файла', Icons.chat_bubble_outline),
  ('Комментарий к файлу', Icons.add_comment_outlined),
  ('Неотправленные комментарии', Icons.mode_comment_outlined),
  ('Закрытые комментарии', Icons.mark_chat_read_outlined),
  ('Панель: Плитки', Icons.dashboard_outlined),
  ('Панель: Датчик', Icons.speed_outlined),
  ('Панель: График', Icons.insights_outlined),
  ('Панель: Микросхема', Icons.memory_outlined),
  ('Панель: Хранилище', Icons.storage_outlined),
  ('Панель: Облако', Icons.cloud_outlined),
  ('Панель: Терминал', Icons.terminal_outlined),
  ('Панель: Код', Icons.code_outlined),
  ('Панель: Жук', Icons.bug_report_outlined),
  ('Панель: Колба', Icons.science_outlined),
  ('Панель: Ключ', Icons.build_outlined),
  ('Панель: Ракета', Icons.rocket_launch_outlined),
  ('Панель: Флаг', Icons.flag_outlined),
  ('Панель: Звезда', Icons.star_outline),
  ('Панель: Закладка', Icons.bookmark_outline),
  ('Панель: Молния', Icons.bolt_outlined),
  ('Панель: Часы', Icons.schedule_outlined),
  ('Панель: Календарь', Icons.event_outlined),
  ('Панель: Колокольчик', Icons.notifications_outlined),
  ('Панель: Телефон', Icons.smartphone_outlined),
  ('Панель: Палитра', Icons.palette_outlined),
  ('Панель: Книга', Icons.menu_book_outlined),
  ('Панель: Лампочка', Icons.lightbulb_outline),
  ('Панель: Чашка', Icons.coffee_outlined),
];

/// The Material fonts that ship with the SDK the test runs on.
Directory materialFonts() {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) {
    final fonts = Directory('$root/bin/cache/artifacts/material_fonts');
    if (fonts.existsSync()) return fonts;
  }
  var dir = File(Platform.resolvedExecutable).parent;
  while (dir.path != dir.parent.path) {
    final fonts = Directory('${dir.path}/material_fonts');
    if (fonts.existsSync()) return fonts;
    dir = dir.parent;
  }
  throw StateError('no material_fonts in the Flutter SDK this test runs on');
}

class Entry {
  const Entry(this.name, this.drawn);
  final String name;
  final Widget Function(ThemeData theme, double size) drawn;
}

/// The colours a sign wears where the panel draws it: its ink and, where it
/// has one, its second colour. A sign drawn in several colours by the state
/// of its row is drawn once for each, under the state's name. The switch has
/// no default, so a new sign does not compile here until it is given its
/// colours.
List<(String, Color?, Color?)> coloursOf(AgentSign sign, ThemeData t) {
  final b = t.brightness;
  final grey = t.colorScheme.onSurfaceVariant;
  final red = t.colorScheme.error;
  final quiet = quieted(t, t.textTheme.bodySmall)!.color;
  final quieter = quietedFurther(t, t.textTheme.bodySmall)!.color;
  return switch (sign) {
    AgentSign.cup || AgentSign.windowed => [('', markMoving(b), markLamp(b))],
    AgentSign.ringing ||
    AgentSign.windowedRinging => [('', markCalling(b), markRings(b))],
    AgentSign.unwatched ||
    AgentSign.wifiCrossed ||
    AgentSign.plugCrossed => [('', quieter, quiet)],
    AgentSign.stuck ||
    AgentSign.plug ||
    AgentSign.wifi ||
    AgentSign.radio ||
    AgentSign.emulator => [('', markMoving(b), null)],
    AgentSign.waiting => [('', markWaitingSeen(b), markDrop(b))],
    AgentSign.failedRinging => [
      ('', markFailed(t.colorScheme), markFailedRings(t.colorScheme)),
    ],
    AgentSign.failed => [('', markFailedSeen(t.colorScheme), markDrop(b))],
    AgentSign.asleep => [('', markSleeping(b), markDropAsleep(b))],
    AgentSign.ended => [('', quieter, null)],
    // A session's run past the queue, quiet in the Runs block (task 150).
    AgentSign.bypass => [('', quiet, null)],
    AgentSign.viewer => [('', headingByTheOwner(b), null)],
    AgentSign.shell => [('', quieter, null)],
    AgentSign.shellSolid => [('', sectionHueColour(SectionHue.grey, b), null)],
    AgentSign.shellLit => [('', markMoving(b), markLamp(b))],
    AgentSign.folder ||
    AgentSign.gear ||
    AgentSign.tag ||
    AgentSign.chart ||
    AgentSign.chip ||
    AgentSign.phone ||
    AgentSign.gauge ||
    AgentSign.queue ||
    AgentSign.checklist ||
    AgentSign.tree ||
    AgentSign.plusMinus ||
    AgentSign.bars ||
    AgentSign.heldFull ||
    AgentSign.heldCompact ||
    AgentSign.heldLine ||
    AgentSign.memory => [('', sectionHueColour(SectionHue.grey, b), null)],
    // In a section's colour on a project's row (task 41).
    AgentSign.github ||
    AgentSign.gitlab => [('', sectionHueColour(SectionHue.violet, b), null)],
    AgentSign.swatch ||
    AgentSign.swatchRing => [('', sectionHueColour(SectionHue.green, b), null)],
    AgentSign.padlock => [('', markCalling(b), null)],
    AgentSign.pause => [
      ('', grey, null),
      ('придержана', headingByTheOwner(b), null),
    ],
    AgentSign.padlockSolid => [
      ('сессии', sessionColour(t), null),
      ('владельца', headingByTheOwner(b), null),
    ],
    AgentSign.power ||
    AgentSign.stop ||
    AgentSign.error ||
    AgentSign.mismatch ||
    AgentSign.eraser ||
    AgentSign.warning ||
    AgentSign.clock ||
    AgentSign.lid => [('', red, null)],
    AgentSign.robotAsleep ||
    AgentSign.robot ||
    AgentSign.robotStaring => [('', t.colorScheme.primary, null)],
    AgentSign.up ||
    AgentSign.down ||
    AgentSign.upload ||
    AgentSign.eye ||
    AgentSign.eyeShut ||
    AgentSign.plus ||
    AgentSign.tick ||
    AgentSign.pin ||
    AgentSign.pinned ||
    AgentSign.cross ||
    AgentSign.comment ||
    AgentSign.play ||
    AgentSign.login ||
    AgentSign.padlockCrossed ||
    AgentSign.copy ||
    AgentSign.link ||
    AgentSign.magnifier ||
    AgentSign.larger ||
    AgentSign.smaller ||
    AgentSign.globe ||
    AgentSign.person ||
    AgentSign.branch ||
    AgentSign.commit ||
    AgentSign.pullRequest ||
    AgentSign.more ||
    AgentSign.sliders ||
    AgentSign.funnel ||
    AgentSign.sort ||
    AgentSign.calendar ||
    AgentSign.tickRing ||
    AgentSign.pauseRing ||
    AgentSign.info ||
    AgentSign.pencil ||
    AgentSign.grip ||
    AgentSign.hourglass ||
    AgentSign.sectionsApart ||
    AgentSign.sectionsInside ||
    AgentSign.code ||
    AgentSign.codeSolid ||
    AgentSign.finder ||
    AgentSign.finderSolid ||
    AgentSign.undo ||
    // A repeating routine's arrows in its violet (task 393).
    AgentSign.repeat => [('', trackerRoutineColour(b), null)],
    // A routine of one run's alarm clock in its violet (tasks 324 and
    // 393).
    AgentSign.alarm => [('', trackerRoutineColour(b), null)],
    // The bolt of a routine on events in its violet (task 383).
    AgentSign.bolt => [('', trackerRoutineColour(b), null)],
    AgentSign.bin => [('', grey, null), ('на ряду', red, null)],
    // The kinds of task (task 101), filling their box (task 324); the
    // wrench of a row's button stays its size, tech debt is its own sign.
    AgentSign.sparkles => [
      ('', trackerTypeColour(null, TrackerTypeKey.feature, b), null),
    ],
    AgentSign.bug => [
      ('', trackerTypeColour(null, TrackerTypeKey.bug, b), null),
    ],
    // The states of a merge or pull request (task 645).
    AgentSign.reviewMerged => [
      ('', reviewSignColour(t, ReviewSign.merged), null),
    ],
    AgentSign.reviewClosed => [
      ('', reviewSignColour(t, ReviewSign.closed), null),
    ],
    AgentSign.reviewDraft => [
      ('', reviewSignColour(t, ReviewSign.draft), null),
    ],
    AgentSign.reviewRunning => [
      ('', reviewSignColour(t, ReviewSign.running), null),
    ],
    AgentSign.reviewApproved => [
      ('', reviewSignColour(t, ReviewSign.approved), null),
    ],
    AgentSign.reviewOpen => [('', reviewSignColour(t, ReviewSign.open), null)],
    // An epic, in its colour: here a blue one, of its own section (task 245).
    AgentSign.peak => [('', sectionHueColour(SectionHue.blue, b), null)],
    AgentSign.wrench => [('', grey, null)],
    AgentSign.debt => [
      ('', trackerTypeColour(null, TrackerTypeKey.debt, b), null),
    ],
  };
}

final ownSigns = [
  for (final sign in AgentSign.values)
    for (final (index, (state, _, _)) in coloursOf(
      sign,
      saqlumeDarkTheme,
    ).indexed)
      Entry(state.isEmpty ? sign.name : '${sign.name} · $state', (t, s) {
        final (_, colour, accent) = coloursOf(sign, t)[index];
        // Only the calling robots read the lamp.
        return AgentMark(
          sign,
          color: colour,
          accent: accent,
          lamp: markLamp(t.brightness),
          size: s,
        );
      }),
];

/// The signs `SignStyle.cups` draws as cups, in the colours of the same rows;
/// the robots' own are the section above.
const cupDrawn = <AgentSign>[
  AgentSign.cup,
  AgentSign.ringing,
  AgentSign.unwatched,
  AgentSign.stuck,
  AgentSign.windowed,
  AgentSign.windowedRinging,
  AgentSign.waiting,
  AgentSign.failedRinging,
  AgentSign.failed,
  AgentSign.asleep,
  AgentSign.ended,
  AgentSign.robotAsleep,
  AgentSign.robot,
  AgentSign.robotStaring,
  AgentSign.lid,
];

final ownCups = [
  for (final sign in cupDrawn)
    Entry(sign.name, (t, s) {
      final (_, colour, accent) = coloursOf(sign, t).first;
      return SignStyleScope(
        style: SignStyle.cups,
        child: AgentMark(
          sign,
          color: colour,
          accent: accent,
          lamp: markLamp(t.brightness),
          steam: markSteam(t.brightness),
          size: s,
        ),
      );
    }),
];

/// The status bar's thermometer at each of the machine's heat levels, in
/// the colours the bar draws it in.
final heatSigns = [
  for (final level in ThermalLevel.values)
    Entry(
      'HeatSign · ${level.name}',
      (t, s) => HeatSign(
        level: level,
        size: s,
        glass: statusBarQuiet(t),
        fill: heatColour(t, level),
      ),
    ),
];

/// The picker's check, on and not (task 628), in the picker's colours.
final pickerChecks = [
  for (final on in [true, false])
    Entry(
      'PickerCheck (${on ? 'выбран' : 'не выбран'})',
      (t, s) => SizedBox.square(
        dimension: s,
        child: FittedBox(
          child: PickerCheck(
            grid: TrackerGrid.of(consoleTextStyle),
            on: on,
            fill: drawerLineColours(t.brightness, questionPaint).line,
            tick: consoleTheme(t.brightness).background,
            edge: quiet(t),
          ),
        ),
      ),
    ),
];

final otherDrawings = [
  ...pickerChecks,
  Entry(
    'FoldMark (открыт)',
    (t, s) =>
        FoldMark(folded: false, color: t.colorScheme.onSurfaceVariant, size: s),
  ),
  Entry(
    'FoldMark (свёрнут)',
    (t, s) =>
        FoldMark(folded: true, color: t.colorScheme.onSurfaceVariant, size: s),
  ),
  Entry(
    'BlockFoldMark (открыт)',
    (t, s) => BlockFoldMark(
      folded: false,
      color: t.colorScheme.onSurfaceVariant,
      size: s,
    ),
  ),
  Entry(
    'BlockFoldMark (свёрнут)',
    (t, s) => BlockFoldMark(
      folded: true,
      color: t.colorScheme.onSurfaceVariant,
      size: s,
    ),
  ),
  Entry(
    'Icicles',
    (t, s) => s < 20
        ? const SizedBox.shrink()
        : SizedBox(
            width: 120,
            height: s,
            child: Stack(
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: CompactBlock.lineColour),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                const Positioned.fill(
                  child: Icicles(colour: CompactBlock.frameColour),
                ),
              ],
            ),
          ),
  ),
];

final vendorSigns = [
  Entry(
    'claude',
    (t, s) => VendorMark(AgentVendor.claude, color: claudeColour, size: s),
  ),
  Entry(
    'claude · тихий',
    (t, s) => VendorMark(AgentVendor.claude, color: quiet(t), size: s),
  ),
  Entry(
    'codex',
    (t, s) => VendorMark(
      AgentVendor.codex,
      color: Color.lerp(t.colorScheme.onSurface, quiet(t), 0.5)!,
      size: s,
    ),
  ),
  Entry(
    'codex · тихий',
    (t, s) => VendorMark(AgentVendor.codex, color: quiet(t), size: s),
  ),
];

final platformSigns = [
  Entry(
    'android',
    (t, s) => PlatformMark(
      DevicePlatform.android,
      color: platformColour(DevicePlatform.android, t.brightness),
      size: s,
    ),
  ),
  Entry(
    'android · тихий',
    (t, s) => PlatformMark(DevicePlatform.android, color: quiet(t), size: s),
  ),
  Entry(
    'apple',
    (t, s) => PlatformMark(
      DevicePlatform.apple,
      color: platformColour(DevicePlatform.apple, t.brightness),
      size: s,
    ),
  ),
  Entry(
    'apple · тихий',
    (t, s) => PlatformMark(DevicePlatform.apple, color: quiet(t), size: s),
  ),
];

final glyphs = [
  for (final (name, icon) in materialGlyphs)
    Entry(
      name,
      (t, s) => Icon(icon, color: t.colorScheme.onSurfaceVariant, size: s),
    ),
];

Color quiet(ThemeData t) => quieted(t, t.textTheme.bodySmall)!.color!;

Widget cell(ThemeData t, Entry e, {double width = 86}) => SizedBox(
  width: width,
  child: Column(
    children: [
      SizedBox(height: 40, child: Center(child: e.drawn(t, 40))),
      const SizedBox(height: 6),
      SizedBox(height: 14, child: Center(child: e.drawn(t, 14))),
      const SizedBox(height: 4),
      Text(
        e.name,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 9.5, color: quiet(t)),
      ),
      const SizedBox(height: 10),
    ],
  ),
);

Widget section(
  ThemeData t,
  String title,
  List<Entry> entries, {
  double width = 86,
}) => Padding(
  padding: const EdgeInsets.only(top: 12),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: TextStyle(fontSize: 12, color: t.colorScheme.onSurface),
      ),
      const SizedBox(height: 8),
      Wrap(children: [for (final e in entries) cell(t, e, width: width)]),
    ],
  ),
);

Widget sheet(ThemeData theme) => Theme(
  data: theme,
  child: Material(
    color: theme.colorScheme.surface,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: SizedBox(
        width: 516,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Значки saqlume · ${theme.brightness == Brightness.dark ? 'тёмная' : 'светлая'} тема',
              style: TextStyle(
                fontSize: 14,
                color: theme.colorScheme.onSurface,
              ),
            ),
            section(
              theme,
              'Свои знаки, AgentSign (lib/panel/blocks/agent_marks.dart)',
              ownSigns,
            ),
            section(
              theme,
              'Те же знаки чашками, SignStyle.cups (меню «Вид», «Значки», «Чашки»)',
              ownCups,
            ),
            section(
              theme,
              'Другие свои рисунки панели (lib/panel/compact_block.dart)',
              otherDrawings,
              width: 129,
            ),
            section(
              theme,
              'Градусник полосы состояния, HeatSign (lib/window/heat_sign.dart)',
              heatSigns,
            ),
            section(
              theme,
              'Знаки программ, VendorMark (lib/panel/blocks/vendor_mark.dart)',
              vendorSigns,
            ),
            section(
              theme,
              'Знаки платформ, PlatformMark (lib/panel/blocks/platform_mark.dart)',
              platformSigns,
            ),
            if (glyphs.isNotEmpty)
              section(theme, 'Material', glyphs, width: 129),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  // The icicles' sizes are thrown at each frost: the picture throws them from
  // one seed, so that it changes only when the drawing does.
  setUp(() => Icicles.dice = () => math.Random(7));
  tearDown(() => Icicles.dice = math.Random.new);
  setUpAll(() async {
    final fonts = materialFonts();
    Future<void> load(String family, String file) async {
      final bytes = File('${fonts.path}/$file').readAsBytesSync();
      final loader = FontLoader(
        family,
      )..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)));
      await loader.load();
    }

    await load('Roboto', 'Roboto-Regular.ttf');
    await load('MaterialIcons', 'MaterialIcons-Regular.otf');
  });

  testWidgets('the catalog of the app\'s icons', (tester) async {
    tester.view.physicalSize = const Size(2200, 8660);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: key,
            child: DefaultTextStyle(
              style: const TextStyle(fontFamily: 'Roboto'),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [sheet(saqlumeDarkTheme), sheet(saqlumeTheme)],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('docs/icons.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  });
}
