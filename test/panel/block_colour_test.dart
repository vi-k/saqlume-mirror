import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/core/native/native_control.dart' show StatusAppearance;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/block_colour.dart';
import 'package:saqlume/panel/block_fold.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/blocks/session_sections.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/window/window_layout.dart';

/// «дать выбор цвета всем блокам в панелях, по умолчанию серый, и, как
/// в беседе, возможность выбрать цвет сессии» (task 54, the owner,
/// 2026-12-01).
void main() {
  const kind = CompactBlockKind.git;
  const violet = SectionPaint(hue: SectionHue.violet, step: 0, byOwner: true);
  final band = find.byKey(const ValueKey('block-band'));
  final ground = find.byKey(const ValueKey('block-ground'));

  /// A block of [kind] under a scope of the blocks' colours that holds
  /// [chosen], the session `s1` standing in a violet section.
  Future<void> show(
    WidgetTester tester, {
    Map<CompactBlockKind, DrawerColour> chosen = const {},
    String? session = 's1',
    SectionHue machine = SectionHue.grey,
    CompactBlockKind? foldKind = kind,
  }) async {
    final sections = SessionSections()..take({'s1': (paint: violet, depth: 0)});
    addTearDown(sections.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: SessionSectionsScope(
            notifier: sections,
            child: BlockColoursScope(
              chosen: chosen,
              onChoose: (_, _) {},
              session: session,
              machine: machine,
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 300,
                  child: BlockFold(
                    folded: false,
                    onFold: ({required folded}) {},
                    kind: foldKind,
                    child: const CompactBlock(
                      title: 'Git',
                      empty: 'Nothing',
                      rows: [CompactRow(label: 'main')],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// What the block wears: its band, its ground and its name, by [paint] —
  /// those of a section of the Agents block in the same colour: «и заголовок,
  /// и фон должны быть такими же, как в агентах» (the owner, 2026-12-11, task
  /// 268).
  void wears(WidgetTester tester, SectionPaint paint) {
    final theme = Theme.of(tester.element(band));
    final tint = paint.colour(theme.brightness);
    Color? colourOf(Finder box) =>
        (tester.widget<DecoratedBox>(box).decoration as BoxDecoration).color;
    expect(colourOf(band), headingBand(theme, tint));
    expect(colourOf(ground), tintedGround(theme, tint));
    expect(
      tester.widget<Text>(find.text('Git')).style?.color,
      paint.words(theme.brightness),
    );
  }

  testWidgets('a block with no colour chosen wears grey', (tester) async {
    await show(tester);
    wears(tester, defaultSectionPaint);
  });

  testWidgets('a colour of the palette chosen for the block is worn on its '
      'band, its ground and its name', (tester) async {
    await show(tester, chosen: {kind: const DrawerColour.hue(SectionHue.red)});
    wears(
      tester,
      const SectionPaint(hue: SectionHue.red, step: 0, byOwner: true),
    );
  });

  testWidgets('the session\'s colour is that of its section in the Agents '
      'block, grey with no session in the centre', (tester) async {
    await show(tester, chosen: {kind: const DrawerColour.session()});
    wears(tester, violet);

    await show(
      tester,
      chosen: {kind: const DrawerColour.session()},
      session: null,
    );
    wears(tester, defaultSectionPaint);
  });

  // «добавь графикам, происшествиям и процессам возможность
  // автоматически менять цвет в зависимости от состояния машины: красный,
  // оранжевый, серый» (task 54, the owner, 2026-12-03).
  testWidgets('the machine\'s colour follows the machine\'s state: red, '
      'orange, grey, and red again', (tester) async {
    const alerts = CompactBlockKind.alerts;
    const chosen = {alerts: DrawerColour.machine()};
    for (final hue in [
      SectionHue.red,
      SectionHue.orange,
      SectionHue.grey,
      SectionHue.red,
    ]) {
      await show(tester, chosen: chosen, machine: hue, foldKind: alerts);
      wears(tester, SectionPaint(hue: hue, step: 0, byOwner: true));
    }
  });

  // «цвет блоков в спокойном состоянии машины: вернуть серый» (task 85, the
  // owner, 2026-12-04), after a day of green.
  test('the machine\'s state gives red for a critical incident, orange for '
      'a warning, and grey for none or for a machine not measured', () {
    expect(machineHue(StatusAppearance.critical), SectionHue.red);
    expect(machineHue(StatusAppearance.warning), SectionHue.orange);
    expect(machineHue(StatusAppearance.healthy), SectionHue.grey);
    expect(machineHue(StatusAppearance.disconnected), SectionHue.grey);
  });

  test('only the charts, the incidents and the processes may wear the '
      'machine\'s colour', () {
    expect(
      [
        for (final kind in CompactBlockKind.values)
          if (blockTakesMachine(kind)) kind,
      ],
      [
        CompactBlockKind.charts,
        CompactBlockKind.alerts,
        CompactBlockKind.processes,
      ],
    );
  });

  testWidgets('a choice for another block, or a block the panel does not '
      'name, leaves it grey', (tester) async {
    await show(
      tester,
      chosen: {
        CompactBlockKind.trackerBacklog: const DrawerColour.hue(SectionHue.red),
      },
    );
    wears(tester, defaultSectionPaint);

    await show(
      tester,
      chosen: {kind: const DrawerColour.hue(SectionHue.red)},
      foldKind: null,
    );
    wears(tester, defaultSectionPaint);
  });

  /// The review of 2026-12-02: every block of both sides, the ones the panel
  /// keeps built on purpose among them, was rebuilt on a change of the
  /// centre.
  testWidgets('a change of the session in the centre rebuilds only a block '
      'that wears the session\'s colour, and a choice only its block', (
    tester,
  ) async {
    final sections = SessionSections()..take({'s1': (paint: violet, depth: 0)});
    addTearDown(sections.dispose);
    _builds.clear();
    _painted.clear();
    Future<void> scope(
      Map<CompactBlockKind, DrawerColour> chosen,
      String? session, {
      SectionHue machine = SectionHue.grey,
    }) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SessionSectionsScope(
          notifier: sections,
          child: BlockColoursScope(
            chosen: chosen,
            onChoose: (_, _) {},
            session: session,
            machine: machine,
            child: const Column(
              children: [
                _Wearer(CompactBlockKind.git),
                _Wearer(CompactBlockKind.trackerBacklog),
                _Wearer(CompactBlockKind.files),
                _Wearer(CompactBlockKind.alerts),
              ],
            ),
          ),
        ),
      ),
    );
    const chosen = {
      CompactBlockKind.git: DrawerColour.hue(SectionHue.red),
      CompactBlockKind.trackerBacklog: DrawerColour.session(),
      CompactBlockKind.alerts: DrawerColour.machine(),
    };
    const red = SectionPaint(hue: SectionHue.red, step: 0, byOwner: true);
    const grey = SectionPaint(hue: SectionHue.grey, step: 0, byOwner: true);

    await scope(chosen, 's1');
    expect(_painted, {
      CompactBlockKind.git: red,
      CompactBlockKind.trackerBacklog: violet,
      CompactBlockKind.files: defaultSectionPaint,
      CompactBlockKind.alerts: grey,
    });
    expect(_builds, {
      CompactBlockKind.git: 1,
      CompactBlockKind.trackerBacklog: 1,
      CompactBlockKind.files: 1,
      CompactBlockKind.alerts: 1,
    });

    await scope(chosen, 's2');
    expect(_painted[CompactBlockKind.trackerBacklog], defaultSectionPaint);
    expect(_builds, {
      CompactBlockKind.git: 1,
      CompactBlockKind.trackerBacklog: 2,
      CompactBlockKind.files: 1,
      CompactBlockKind.alerts: 1,
    }, reason: 'the centre moved: only the block wearing the session');

    await scope({
      ...chosen,
      CompactBlockKind.git: const DrawerColour.hue(SectionHue.blue),
    }, 's2');
    expect(
      _painted[CompactBlockKind.git],
      const SectionPaint(hue: SectionHue.blue, step: 0, byOwner: true),
    );
    expect(_builds, {
      CompactBlockKind.git: 2,
      CompactBlockKind.trackerBacklog: 2,
      CompactBlockKind.files: 1,
      CompactBlockKind.alerts: 1,
    }, reason: 'the git block\'s colour changed: only it');

    await scope(
      {
        ...chosen,
        CompactBlockKind.git: const DrawerColour.hue(SectionHue.blue),
      },
      's2',
      machine: SectionHue.orange,
    );
    expect(
      _painted[CompactBlockKind.alerts],
      const SectionPaint(hue: SectionHue.orange, step: 0, byOwner: true),
    );
    expect(_builds, {
      CompactBlockKind.git: 2,
      CompactBlockKind.trackerBacklog: 2,
      CompactBlockKind.files: 1,
      CompactBlockKind.alerts: 2,
    }, reason: 'the machine\'s state changed: only the block wearing it');
  });

  group('a layout keeps the blocks\' colours', () {
    WindowLayout layout() => WindowLayout(chartRows: const []);

    test('round trip, and none put back drops the key', () {
      final chosen = layout()
          .withBlockColour(kind, const DrawerColour.hue(SectionHue.blue))
          .withBlockColour(
            CompactBlockKind.trackerBacklog,
            const DrawerColour.session(),
          )
          .withBlockColour(
            CompactBlockKind.charts,
            const DrawerColour.machine(),
          );
      expect(chosen.toJson()['block_colours'], {
        'git': 'blue',
        'trackerBacklog': 'session',
        'charts': 'machine',
      });
      final read = WindowLayout.decode(chosen.encode())!;
      expect(read.blockColours, {
        kind: const DrawerColour.hue(SectionHue.blue),
        CompactBlockKind.trackerBacklog: const DrawerColour.session(),
        CompactBlockKind.charts: const DrawerColour.machine(),
      });
      final back = read.withBlockColour(kind, null);
      expect(back.blockColours.keys, [
        CompactBlockKind.trackerBacklog,
        CompactBlockKind.charts,
      ]);
      expect(
        layout().toJson().containsKey('block_colours'),
        isFalse,
        reason: 'nothing chosen, nothing written',
      );
    });

    // The review of task 54 by codex, 2026-12-03: a reader that kept the
    // triangle for the charts and the incidents alone passed every case.
    test('each block that tells of the machine keeps the machine\'s colour '
        'across a save', () {
      const tellers = [
        CompactBlockKind.charts,
        CompactBlockKind.alerts,
        CompactBlockKind.processes,
      ];
      var chosen = layout();
      for (final teller in tellers) {
        chosen = chosen.withBlockColour(teller, const DrawerColour.machine());
      }
      expect(WindowLayout.decode(chosen.encode())!.blockColours, {
        for (final teller in tellers) teller: const DrawerColour.machine(),
      });
    });

    test('what this build does not know is dropped, and so are the '
        'agents, and the machine\'s colour for a block that cannot wear '
        'it', () {
      expect(
        blockColoursFromJson({
          'git': 'plum',
          'shelf': 'red',
          'agents': 'red',
          'trackerBacklog': 'sky',
          'files': 7,
          'processes': 'mutedTeal',
          'changes': 'machine',
          'alerts': 'machine',
        }),
        {
          CompactBlockKind.trackerBacklog: const DrawerColour.hue(
            SectionHue.sky,
          ),
          CompactBlockKind.processes: const DrawerColour.hue(
            SectionHue.mutedTeal,
          ),
          CompactBlockKind.alerts: const DrawerColour.machine(),
        },
      );
      expect(blockColoursFromJson('git'), isEmpty);
    });

    test("the routines' colour a build before kept under the periodic "
        "tasks' block is theirs (task 393)", () {
      expect(blockColoursFromJson({'trackerPeriodic': 'sky'}), {
        CompactBlockKind.trackerRoutine: const DrawerColour.hue(SectionHue.sky),
      });
    });

    test("the Backlog's colour a build before kept under To Do is its "
        'own (task 584)', () {
      expect(blockColoursFromJson({'todo': 'sky'}), {
        CompactBlockKind.trackerBacklog: const DrawerColour.hue(SectionHue.sky),
      });
    });
  });
}

/// How many times a stand-in for a block of a kind was built, and the paint
/// it last wore.
final _builds = <CompactBlockKind, int>{};
final _painted = <CompactBlockKind, SectionPaint>{};

/// A stand-in for a block: asks its paint as a block does, and counts.
class _Wearer extends StatelessWidget {
  const _Wearer(this.kind);

  final CompactBlockKind kind;

  @override
  Widget build(BuildContext context) {
    _builds.update(kind, (n) => n + 1, ifAbsent: () => 1);
    _painted[kind] = blockPaint(context, kind);
    return const SizedBox();
  }
}
